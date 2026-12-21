#import "Core/SGCore.h"
#import "Core/SGHomeKeys.h"
#import "Shared/Navigation/Links.h"
#import "NewReleases.h"

static NSInteger sg_newReleasesPhase;
static NSUInteger sg_newReleasesGeneration;

static BOOL visibleView(UIView *view) {
    if (!view || view.hidden || view.alpha < 0.05 || !view.window) return NO;
    for (UIView *parent = view.superview; parent; parent = parent.superview) {
        if (parent.hidden || parent.alpha < 0.05) return NO;
    }
    return YES;
}

static BOOL exactText(NSString *text, NSString *wanted) {
    return [text isKindOfClass:NSString.class] && text.length &&
           [text caseInsensitiveCompare:wanted] == NSOrderedSame;
}

static BOOL controlHasTitle(UIControl *control, NSString *wanted) {
    if (exactText(control.accessibilityLabel, wanted)) return YES;
    if ([control isKindOfClass:UIButton.class] &&
        exactText([(UIButton *)control titleForState:UIControlStateNormal], wanted)) return YES;
    __block BOOL found = NO;
    SGForEachView(control, ^(UIView *view) {
        if (found || ![view isKindOfClass:UILabel.class]) return;
        if (exactText(((UILabel *)view).text, wanted)) found = YES;
    });
    return found;
}

static UIControl *findControl(UIView *root, NSString *title, BOOL requireVisible) {
    __block UIControl *match = nil;
    SGForEachView(root, ^(UIView *view) {
        if (![view isKindOfClass:UIControl.class]) return;
        UIControl *control = (UIControl *)view;
        if (!control.enabled || (requireVisible && !visibleView(control))) return;
        // Prefer the innermost actual button over an enclosing control that merely contains its label.
        if (controlHasTitle(control, title)) match = control;
    });
    return match;
}

static void revealHomePills(UIView *scroll) {
    [[NSNotificationCenter defaultCenter] postNotificationName:SGHomeRevealFilterPillsNotification object:@YES];
    for (UIView *view = scroll; view; view = view.superview) {
        view.hidden = NO;
        view.alpha = 1;
        view.userInteractionEnabled = YES;
        view.accessibilityElementsHidden = NO;
        if ([NSStringFromClass(view.class) containsString:@"HomeHeaderView"]) break;
    }
}

static void advanceNewReleases(UIWindow *window) {
    NSInteger phase = sg_newReleasesPhase;
    if (!phase || !window) return;

    __block UIView *pillScroll = nil;
    SGForEachView(window, ^(UIView *view) {
        if (!pillScroll && [NSStringFromClass(view.class) containsString:@"PillScrollView"]) pillScroll = view;
    });
    if (pillScroll) revealHomePills(pillScroll);

    if (phase == 1) {
        UIControl *music = pillScroll ? findControl(pillScroll, @"Music", YES) : nil;
        if (!music) return;
        sg_newReleasesPhase = 2;
        SGLog(@"new releases: selecting Home Music filter");
        [music sendActionsForControlEvents:UIControlEventTouchUpInside];
        return;
    }

    // Following belongs to the Home filter strip. Searching the whole window can
    // accidentally hit an unrelated control and leave the user on an empty page.
    UIControl *following = pillScroll ? findControl(pillScroll, @"Following", YES) : nil;
    if (!following) return;

    SGLog(@"new releases: selecting Music Following feed");
    [following sendActionsForControlEvents:UIControlEventTouchUpInside];
    sg_newReleasesPhase = 0;
    [[NSNotificationCenter defaultCenter] postNotificationName:SGHomeRevealFilterPillsNotification object:@NO];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"SGRNewReleasesHeadingOverrideNotification" object:@YES];
}

void SGOpenNewReleasesTab(void) {
    sg_newReleasesPhase = 1;
    NSUInteger generation = ++sg_newReleasesGeneration;
    NSURL *home = [NSURL URLWithString:@"spotify:home"];
    [[NSNotificationCenter defaultCenter] postNotificationName:SGHomeRevealFilterPillsNotification object:@YES];
    if (!SGOpenSpotifyURI(home)) {
        sg_newReleasesPhase = 0;
        [[NSNotificationCenter defaultCenter] postNotificationName:SGHomeRevealFilterPillsNotification object:@NO];
        SGLog(@"new releases: Spotify Home could not be opened");
        return;
    }
    SGLog(@"new releases: opened Home, waiting for Music and Following filters");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (sg_newReleasesGeneration == generation && sg_newReleasesPhase) {
            sg_newReleasesPhase = 0;
            [[NSNotificationCenter defaultCenter] postNotificationName:SGHomeRevealFilterPillsNotification object:@NO];
            SGLog(@"new releases: filter navigation timed out; left Spotify on Home");
        }
    });
}

%hook UIWindow
- (void)layoutSubviews {
    %orig;
    if (sg_newReleasesPhase) advanceNewReleases((UIWindow *)self);
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"_TtC14Home_PillUIKit14PillScrollView"]);
}
