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

static char kSGPageDefaultHeroKey;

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

// Refresh the shared page surface when returning from a theme selection.
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.tableView.backgroundColor = SGPageBackground();
    self.tableView.separatorColor = [UIColor colorWithWhite:1 alpha:0.1];

    // Theme/accent presets can change while another settings page is pushed.
    // Refresh the visible card layers when returning without reloading controls.
    for (UITableViewCell *cell in self.tableView.visibleCells) {
        SGApplyTaurusFeatureCard(cell, nil);
    }
}

// Inset grouped cards on Spotify's dark grey, a hairline between the rows of a card.
- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.tableView.backgroundColor = SGPageBackground();
    self.tableView.separatorColor = [UIColor colorWithWhite:1 alpha:0.1];
    self.tableView.sectionHeaderTopPadding = 0;

    // Give ordinary Taurus settings pages a branded hero when they do not provide
    // a purpose-built header of their own. Subclasses can still replace this freely.
    BOOL hasSettingsRows = NO;
    NSInteger sections = [self numberOfSectionsInTableView:self.tableView];
    for (NSInteger section = 0; section < sections && !hasSettingsRows; section++) {
        hasSettingsRows = [self tableView:self.tableView numberOfRowsInSection:section] > 0;
    }
    if (!self.tableView.tableHeaderView && self.title.length && hasSettingsRows) {
        UIView *hero = SGTaurusSettingsHero(self.title, SGPageHeroSubtitle(self.title), SGPageHeroSymbol(self.title));
        objc_setAssociatedObject(self, &kSGPageDefaultHeroKey, hero, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        self.tableView.tableHeaderView = hero;
    }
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

// A shared, restrained reveal for feature-page rows. Because this lives in SGPage,
// Audio Effects, Lyrics settings, preset lists and other SGPage descendants inherit it.
// The index-path marker prevents cells animating repeatedly while the user scrolls.
- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    SGApplyTaurusFeatureCard(cell, nil);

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
