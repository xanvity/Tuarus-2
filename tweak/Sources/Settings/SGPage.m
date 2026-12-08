#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>
#import "SGPage.h"
#import "SGPageStyle.h"
#import "Core/SGCore.h"

static BOOL sg_pagesConform;
static char kSGPageAnimatedIndexPathKey;

@implementation SGPage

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

    if (UIAccessibilityIsReduceMotionEnabled() || !UIView.areAnimationsEnabled) return;

    NSString *identity = [NSString stringWithFormat:@"%@:%p:%ld:%ld",
        NSStringFromClass(self.class), self, (long)indexPath.section, (long)indexPath.row];
    NSString *lastIdentity = objc_getAssociatedObject(cell, &kSGPageAnimatedIndexPathKey);
    if ([lastIdentity isEqualToString:identity]) return;
    objc_setAssociatedObject(cell, &kSGPageAnimatedIndexPathKey, identity, OBJC_ASSOCIATION_COPY_NONATOMIC);

    NSTimeInterval delay = MIN(0.16, ((NSTimeInterval)indexPath.section * 0.035) +
        ((NSTimeInterval)indexPath.row * 0.022));

    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @0.0;
    fade.toValue = @1.0;

    CABasicAnimation *lift = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
    lift.fromValue = @9.0;
    lift.toValue = @0.0;

    CABasicAnimation *settle = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    settle.fromValue = @0.985;
    settle.toValue = @1.0;

    CAAnimationGroup *reveal = [CAAnimationGroup animation];
    reveal.animations = @[fade, lift, settle];
    reveal.duration = 0.36;
    reveal.beginTime = CACurrentMediaTime() + delay;
    reveal.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.22 :0.61 :0.36 :1.0];
    reveal.removedOnCompletion = YES;
    [cell.layer addAnimation:reveal forKey:@"taurus.page.rowReveal"];
}

// A short tactile-scale response shared by every interactive row on Taurus pages.
// This is visual-only: it does not intercept the control or change selection behavior.
- (void)tableView:(UITableView *)table didHighlightRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [table cellForRowAtIndexPath:indexPath];
    if (!cell || UIAccessibilityIsReduceMotionEnabled()) return;

    CABasicAnimation *press = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    press.fromValue = @1.0;
    press.toValue = @0.985;
    press.duration = 0.11;
    press.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    press.fillMode = kCAFillModeForwards;
    press.removedOnCompletion = NO;
    [cell.contentView.layer addAnimation:press forKey:@"taurus.page.rowPress"];
}

- (void)tableView:(UITableView *)table didUnhighlightRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [table cellForRowAtIndexPath:indexPath];
    if (!cell) return;

    [cell.contentView.layer removeAnimationForKey:@"taurus.page.rowPress"];
    if (UIAccessibilityIsReduceMotionEnabled()) return;

    CABasicAnimation *release = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    release.fromValue = @0.985;
    release.toValue = @1.0;
    release.duration = 0.20;
    release.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.20 :0.75 :0.25 :1.0];
    [cell.contentView.layer addAnimation:release forKey:@"taurus.page.rowRelease"];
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
