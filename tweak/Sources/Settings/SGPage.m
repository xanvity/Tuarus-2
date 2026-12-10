#import <objc/runtime.h>
#import "SGPage.h"
#import "SGPageStyle.h"
#import "Core/SGCore.h"
#import "Shared/CustomBackgrounds/CustomBackgrounds.h"

static BOOL sg_pagesConform;
@implementation SGPage

// Refresh the shared page surface when returning from a theme selection.
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    SGCustomBackgroundApplyToView(self.tableView);
    self.tableView.backgroundColor = SGCustomBackgroundIsEnabled() ? UIColor.clearColor : SGPageBackground();
    self.tableView.separatorColor = [UIColor colorWithWhite:1 alpha:0.1];

    // Theme/accent presets can change while another settings page is pushed.
    // Refresh the visible card layers when returning without reloading controls.
    for (UITableViewCell *cell in self.tableView.visibleCells) {
        SGApplyLiquidGlassToCell(cell);
    }
}

// Inset grouped cards on Spotify's dark grey, a hairline between the rows of a card.
- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.tableView.backgroundColor = SGPageBackground();
    self.tableView.separatorColor = [UIColor colorWithWhite:1 alpha:0.1];
    self.tableView.sectionHeaderTopPadding = 0;
}

// A shared, restrained reveal for feature-page rows. Because this lives in SGPage,
// Audio Effects, Lyrics settings, preset lists and other SGPage descendants inherit it.
// The index-path marker prevents cells animating repeatedly while the user scrolls.

- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    SGApplyLiquidGlassToCell(cell);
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
    // Swift's own name for the protocol, which is what the runtime registers it under.
    Protocol *page = objc_getProtocol("_TtP19Tome_PageAttributes17SPTPageController_") ?: objc_getProtocol("SPTPageController");
    sg_pagesConform = page && class_addProtocol(SGPage.class, page);
    if (!sg_pagesConform) SGLog(@"SPTPageController not found, the mod's pages are presented instead of pushed");
}

void SGShowPage(UIViewController *owner, UIViewController *page) {
    if (owner.navigationController && sg_pagesConform) [owner.navigationController pushViewController:page animated:YES];
    else [owner presentViewController:[[UINavigationController alloc] initWithRootViewController:page] animated:YES completion:nil];
}
