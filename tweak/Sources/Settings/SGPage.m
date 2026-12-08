#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>
#import "SGPage.h"
#import "SGPageStyle.h"
#import "Core/SGCore.h"

static BOOL sg_pagesConform;
static char kSGPageAnimatedIndexPathKey;
static char kSGPageAnimatedHeaderKey;
static char kSGPageAnimatedSectionHeaderKey;
static char kSGPagePressAnimatorKey;

@implementation SGPage

// Refresh the shared page surface when returning from a theme selection.
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.tableView.backgroundColor = SGPageBackground();
    self.tableView.separatorColor = [UIColor colorWithWhite:1 alpha:0.1];

    // Theme/accent presets can change while another settings page is pushed.
    // Refresh the visible card layers when returning without reloading controls.
    for (UITableViewCell *cell in self.tableView.visibleCells) {
        NSIndexPath *path = [self.tableView indexPathForCell:cell];
        NSInteger count = path ? [self.tableView.dataSource tableView:self.tableView numberOfRowsInSection:path.section] : 1;
        SGApplyLiquidGlassToCellAtPosition(cell, !path || path.row == 0, !path || path.row == count - 1);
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
    NSInteger count = [table.dataSource tableView:table numberOfRowsInSection:indexPath.section];
    SGApplyLiquidGlassToCellAtPosition(cell, indexPath.row == 0, indexPath.row == count - 1);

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
    if (!cell) return;

    // UIViewPropertyAnimator adds a reversible glass-surface response while the
    // existing Core Animation scale press remains unchanged.
    UIView *surface = cell.backgroundView;
    if (!UIAccessibilityIsReduceMotionEnabled() && UIView.areAnimationsEnabled && surface) {
        surface.alpha = 1.0;
        __weak UITableViewCell *weakCell = cell;
        UIViewPropertyAnimator *surfaceAnimator =
            [[UIViewPropertyAnimator alloc] initWithDuration:0.14
                                                       curve:UIViewAnimationCurveEaseOut
                                                  animations:^{
            surface.alpha = 0.76;
        }];
        __weak UIViewPropertyAnimator *weakAnimator = surfaceAnimator;
        [surfaceAnimator addCompletion:^(UIViewAnimatingPosition position) {
            UITableViewCell *strongCell = weakCell;
            if (strongCell && objc_getAssociatedObject(strongCell, &kSGPagePressAnimatorKey) == weakAnimator) {
                objc_setAssociatedObject(strongCell, &kSGPagePressAnimatorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }];
        objc_setAssociatedObject(cell, &kSGPagePressAnimatorKey, surfaceAnimator, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [surfaceAnimator startAnimation];
    }

    if (UIAccessibilityIsReduceMotionEnabled() || !UIView.areAnimationsEnabled) return;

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

    UIViewPropertyAnimator *surfaceAnimator = objc_getAssociatedObject(cell, &kSGPagePressAnimatorKey);
    if (UIAccessibilityIsReduceMotionEnabled() || !UIView.areAnimationsEnabled) {
        [surfaceAnimator stopAnimation:YES];
        cell.backgroundView.alpha = 1.0;
        objc_setAssociatedObject(cell, &kSGPagePressAnimatorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (surfaceAnimator.state == UIViewAnimatingStateActive) {
        // Reverse the in-flight press instead of starting a competing animation.
        surfaceAnimator.reversed = YES;
    } else if (cell.backgroundView) {
        __weak UITableViewCell *weakCell = cell;
        UIViewPropertyAnimator *releaseAnimator =
            [[UIViewPropertyAnimator alloc] initWithDuration:0.18
                                                       curve:UIViewAnimationCurveEaseOut
                                                  animations:^{
            weakCell.backgroundView.alpha = 1.0;
        }];
        __weak UIViewPropertyAnimator *weakAnimator = releaseAnimator;
        [releaseAnimator addCompletion:^(UIViewAnimatingPosition position) {
            UITableViewCell *strongCell = weakCell;
            if (strongCell && objc_getAssociatedObject(strongCell, &kSGPagePressAnimatorKey) == weakAnimator) {
                objc_setAssociatedObject(strongCell, &kSGPagePressAnimatorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }];
        objc_setAssociatedObject(cell, &kSGPagePressAnimatorKey, releaseAnimator, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [releaseAnimator startAnimation];
    }

    if (UIAccessibilityIsReduceMotionEnabled() || !UIView.areAnimationsEnabled) return;

    CABasicAnimation *release = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    release.fromValue = @0.985;
    release.toValue = @1.0;
    release.duration = 0.20;
    release.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.20 :0.75 :0.25 :1.0];
    [cell.contentView.layer addAnimation:release forKey:@"taurus.page.rowRelease"];
}

// Intro panels and section labels receive the same calm reveal as their rows.
// Each view animates once, even if its table scrolls away and back.
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    UIView *header = self.tableView.tableHeaderView;
    if (!header || CGRectGetHeight(header.bounds) < 1 || UIAccessibilityIsReduceMotionEnabled()) return;
    if ([objc_getAssociatedObject(header, &kSGPageAnimatedHeaderKey) boolValue]) return;
    objc_setAssociatedObject(header, &kSGPageAnimatedHeaderKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    CAAnimationGroup *reveal = [CAAnimationGroup animation];
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @0.0;
    fade.toValue = @1.0;
    CABasicAnimation *lift = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
    lift.fromValue = @12.0;
    lift.toValue = @0.0;
    CABasicAnimation *scale = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    scale.fromValue = @0.99;
    scale.toValue = @1.0;
    reveal.animations = @[fade, lift, scale];
    reveal.duration = 0.42;
    reveal.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.22 :0.61 :0.36 :1.0];
    [header.layer addAnimation:reveal forKey:@"taurus.page.headerReveal"];
}

- (void)tableView:(UITableView *)table willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    if (UIAccessibilityIsReduceMotionEnabled()) return;
    if ([objc_getAssociatedObject(view, &kSGPageAnimatedSectionHeaderKey) boolValue]) return;
    objc_setAssociatedObject(view, &kSGPageAnimatedSectionHeaderKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @0.0;
    fade.toValue = @1.0;
    CABasicAnimation *lift = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
    lift.fromValue = @5.0;
    lift.toValue = @0.0;
    CAAnimationGroup *reveal = [CAAnimationGroup animation];
    reveal.animations = @[fade, lift];
    reveal.duration = 0.28;
    reveal.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [view.layer addAnimation:reveal forKey:@"taurus.page.sectionReveal"];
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
