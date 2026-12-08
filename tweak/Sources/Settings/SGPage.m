#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>
#import "SGPage.h"
#import "SGPageStyle.h"
#import "Core/SGCore.h"
#import "Diagnostics/Diagnostics.h"

static char kSGPageDefaultHeroKey;
static char kSGIsolatedNavigationKey;
static BOOL sg_pagesConform;
static BOOL sg_pageRegistrationAttempted;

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

static NSString *SGPageDiagnosticName(UIViewController *page) {
    NSString *title = page.title;
    if (!title.length && [page isKindOfClass:UITableViewController.class]) {
        title = ((UITableViewController *)page).navigationItem.title;
    }
    return [NSString stringWithFormat:@"%@ (%@)", title.length ? title : @"Untitled", NSStringFromClass(page.class)];
}

@implementation SGPage

- (void)viewWillAppear:(BOOL)animated {
    SGDiagnosticsRecordPageEvent(SGPageDiagnosticName(self), @"VIEW_WILL_APPEAR_BEGIN");
    [super viewWillAppear:animated];
    self.tableView.backgroundColor = SGPageBackground();
    self.tableView.separatorColor = [UIColor colorWithWhite:1 alpha:0.1];
    SGDiagnosticsRecordPageEvent(SGPageDiagnosticName(self), @"VIEW_WILL_APPEAR_END");
}

- (void)viewDidLoad {
    SGDiagnosticsRecordPageEvent(SGPageDiagnosticName(self), @"VIEW_DID_LOAD_BEGIN");
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.tableView.backgroundColor = SGPageBackground();
    self.tableView.separatorColor = [UIColor colorWithWhite:1 alpha:0.1];
    self.tableView.sectionHeaderTopPadding = 0;
    SGDiagnosticsRecordPageEvent(SGPageDiagnosticName(self), @"VIEW_DID_LOAD_END");
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    SGDiagnosticsRecordPageEvent(SGPageDiagnosticName(self), @"VIEW_DID_APPEAR_BEGIN");

    if (self.tableView.tableHeaderView || !self.title.length) {
        SGDiagnosticsRecordPageEvent(SGPageDiagnosticName(self), @"VIEW_DID_APPEAR_END");
        return;
    }

    BOOL hasSettingsRows = NO;
    NSInteger sections = [self numberOfSectionsInTableView:self.tableView];
    for (NSInteger section = 0; section < sections && !hasSettingsRows; section++) {
        hasSettingsRows = [self tableView:self.tableView numberOfRowsInSection:section] > 0;
    }
    if (hasSettingsRows) {
        UIView *hero = SGTaurusSettingsHero(self.title, SGPageHeroSubtitle(self.title), SGPageHeroSymbol(self.title));
        objc_setAssociatedObject(self, &kSGPageDefaultHeroKey, hero, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        self.tableView.tableHeaderView = hero;
    }
    SGDiagnosticsRecordPageEvent(SGPageDiagnosticName(self), @"VIEW_DID_APPEAR_END");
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

- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    SGApplyTaurusFeatureCard(cell, nil);
}

- (NSString *)spt_pageIdentifier {
    return @"spotifyglass";
}

- (BOOL)prefersLiquidGlassNavigationBar {
    if (@available(iOS 26.0, *)) return YES;
    return NO;
}

- (NSURL *)spt_pageURI {
    return [NSURL URLWithString:@"spotify:internal:spotifyglass"];
}

@end

void SGRegisterPages(void) {
    @synchronized (SGPage.class) {
        if (sg_pageRegistrationAttempted) return;
        sg_pageRegistrationAttempted = YES;

        // Spotify registers this Swift protocol under its mangled runtime name.
        // Check for an existing conformance before adding it so repeated startup
        // paths cannot attempt to mutate the class protocol list more than once.
        Protocol *pageProtocol = objc_getProtocol("_TtP19Tome_PageAttributes17SPTPageController_");
        if (!pageProtocol) pageProtocol = objc_getProtocol("SPTPageController");
        sg_pagesConform = pageProtocol &&
            (class_conformsToProtocol(SGPage.class, pageProtocol) ||
             class_addProtocol(SGPage.class, pageProtocol));
        SGLog(sg_pagesConform
            ? @"Taurus pages registered for Spotify native navigation"
            : @"Spotify page protocol unavailable; Taurus uses UIKit navigation fallback");
    }
}

void SGShowPage(UIViewController *owner, UIViewController *page) {
    if (!page) {
        SGDiagnosticsRecordPageEvent(@"nil page passed to SGShowPage", @"PRESENTATION_REJECTED");
        return;
    }

    // Register lazily as well as from the startup hook. This guarantees the
    // conformance is in place before the first Taurus page is pushed.
    SGRegisterPages();

    NSString *pageName = SGPageDiagnosticName(page);
    NSString *ownerName = owner ? SGPageDiagnosticName(owner) : @"no owner";
    SGDiagnosticsRecordPageEvent([NSString stringWithFormat:@"%@; owner=%@", pageName, ownerName], @"PRESENTATION_REQUESTED");

    void (^show)(void) = ^{
        UIViewController *presenter = owner;
        if (!presenter || !presenter.viewIfLoaded.window) presenter = SGTopController();
        if (!presenter) {
            SGDiagnosticsRecordPageEvent(pageName, @"PRESENTATION_ABORTED_NO_PRESENTER");
            return;
        }

        while (presenter.presentedViewController &&
               !presenter.presentedViewController.isBeingDismissed) {
            presenter = presenter.presentedViewController;
        }
        while ([presenter isKindOfClass:UIAlertController.class] && presenter.presentingViewController) {
            presenter = presenter.presentingViewController;
        }
        if (!presenter || presenter.isBeingDismissed || !presenter.viewIfLoaded.window) {
            SGDiagnosticsRecordPageEvent(pageName, @"PRESENTATION_ABORTED_INVALID_PRESENTER");
            return;
        }

        UINavigationController *navigation = presenter.navigationController;
        BOOL isTaurusStack = navigation &&
            objc_getAssociatedObject(navigation, &kSGIsolatedNavigationKey) != nil;

        // Taurus pages use Spotify's own navigation stack whenever it is
        // available. Keep the isolated UIKit stack only as a compatibility
        // fallback for controllers that are not hosted by Spotify navigation.
        if (navigation && !isTaurusStack && sg_pagesConform &&
            !navigation.isBeingDismissed && navigation.viewIfLoaded.window) {
            SGDiagnosticsRecordPageEvent(pageName, @"SPOTIFY_NATIVE_PUSH_BEGIN");
            [navigation pushViewController:page animated:YES];
            SGDiagnosticsRecordPageEvent(pageName, @"SPOTIFY_NATIVE_PUSH_SENT");
            return;
        }

        if (navigation && isTaurusStack && [presenter isKindOfClass:SGPage.class]) {
            SGDiagnosticsRecordPageEvent(pageName, @"TAURUS_STACK_PUSH_BEGIN");
            [navigation pushViewController:page animated:YES];
            SGDiagnosticsRecordPageEvent(pageName, @"TAURUS_STACK_PUSH_SENT");
            return;
        }

        SGDiagnosticsRecordPageEvent(pageName, @"PRESENT_BEGIN");
        UINavigationController *fallback = [[UINavigationController alloc] initWithRootViewController:page];
        objc_setAssociatedObject(fallback, &kSGIsolatedNavigationKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        fallback.modalPresentationStyle = UIModalPresentationFullScreen;
        fallback.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        [presenter presentViewController:fallback animated:YES completion:^{
            SGDiagnosticsRecordPageEvent(pageName, @"PRESENTATION_COMPLETED");
        }];
        SGDiagnosticsRecordPageEvent(pageName, @"PRESENTATION_SENT");
    };

    if (NSThread.isMainThread) show();
    else dispatch_async(dispatch_get_main_queue(), show);
}
