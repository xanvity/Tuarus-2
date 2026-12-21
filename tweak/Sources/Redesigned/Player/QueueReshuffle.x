#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Headers/SPTPlayer.h"
#import "Shared/Lyrics/Lyrics.h"

// Add one compact reshuffle action to Spotify's own queue navigation bar when
// available, with a guarded fallback only if no nav bar is present.
static char kSGQueueReshuffleButtonKey;
static char kSGQueueReshuffleBarItemKey;

static BOOL SGIsNativeQueueController(UIViewController *controller) {
    if (!controller || [controller isKindOfClass:NSClassFromString(@"SGRPlayerQueueController")]) return NO;
    NSString *className = NSStringFromClass(controller.class).lowercaseString;
    NSString *title = controller.title.lowercaseString ?: @"";
    return [className containsString:@"queue"] || [title isEqualToString:@"queue"];
}

static NSUInteger SGUpcomingTrackCount(id<SPTPlayer> player) {
    SPTPlayerState *state = player.state;
    NSArray *future = [state respondsToSelector:@selector(future)] ? state.future : nil;
    return [future isKindOfClass:NSArray.class] ? future.count : 0;
}

static void SGReshuffleUpcomingTracks(void) {
    id<SPTPlayer> player = SGKaraokePlayer();
    if (![player respondsToSelector:@selector(setShufflingContext:)] ||
        SGUpcomingTrackCount(player) < 2) {
        SGLog(@"queue reshuffle: unavailable or fewer than two upcoming tracks");
        return;
    }

    SPTPlayerState *state = player.state;
    if (state.options.shufflingContext) {
        // Turning context shuffle off and back on asks Spotify to generate a fresh
        // order. The current track is not advanced or replaced by either command.
        [player setShufflingContext:NO];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            id<SPTPlayer> currentPlayer = SGKaraokePlayer();
            if (![currentPlayer respondsToSelector:@selector(setShufflingContext:)]) return;
            [currentPlayer setShufflingContext:YES];
            SGLog(@"queue reshuffle: requested a fresh Spotify shuffle order");
        });
    } else {
        [player setShufflingContext:YES];
        SGLog(@"queue reshuffle: enabled Spotify shuffle for upcoming context tracks");
    }
}

@interface SGQueueReshuffleTarget : NSObject
- (void)reshuffle;
@end

@implementation SGQueueReshuffleTarget
- (void)reshuffle {
    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [feedback impactOccurred];
    SGReshuffleUpcomingTracks();
}
@end

static SGQueueReshuffleTarget *SGSharedReshuffleTarget(void) {
    static SGQueueReshuffleTarget *target;
    if (!target) target = [SGQueueReshuffleTarget new];
    return target;
}

static UIImage *SGReshuffleSymbolImage(void) {
    UIImageSymbolConfiguration *symbolConfig =
        [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold];
    return [UIImage systemImageNamed:@"shuffle" withConfiguration:symbolConfig];
}

static UIBarButtonItem *SGMakeQueueReshuffleBarButtonItem(void) {
    UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithImage:SGReshuffleSymbolImage()
                                                             style:UIBarButtonItemStylePlain
                                                            target:SGSharedReshuffleTarget()
                                                            action:@selector(reshuffle)];
    item.tintColor = UIColor.labelColor;
    item.accessibilityLabel = @"Reshuffle upcoming tracks";
    item.accessibilityHint = @"Randomizes the upcoming context tracks without skipping the current song";
    return item;
}

static UIViewController *SGQueueNavTargetController(UIViewController *controller) {
    if (controller.navigationController &&
        !controller.navigationController.navigationBarHidden &&
        controller.navigationController.topViewController == controller) {
        return controller;
    }
    for (UIViewController *child in controller.childViewControllers) {
        if ([child isKindOfClass:UINavigationController.class]) {
            UINavigationController *nav = (UINavigationController *)child;
            if (!nav.navigationBarHidden && nav.topViewController) {
                return nav.topViewController;
            }
        }
    }
    return nil;
}

static BOOL SGInstallReshuffleInNavBar(UIViewController *controller, BOOL hasEnoughTracks) {
    UIViewController *navTarget = SGQueueNavTargetController(controller);
    if (!navTarget) return NO;

    UIBarButtonItem *item = objc_getAssociatedObject(controller, &kSGQueueReshuffleBarItemKey);
    if (!item) {
        item = SGMakeQueueReshuffleBarButtonItem();
        objc_setAssociatedObject(controller, &kSGQueueReshuffleBarItemKey, item, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    NSMutableArray<UIBarButtonItem *> *items = [navTarget.navigationItem.rightBarButtonItems mutableCopy] ?: [NSMutableArray array];
    if (![items containsObject:item]) {
        [items addObject:item];
        navTarget.navigationItem.rightBarButtonItems = items;
    }
    item.enabled = hasEnoughTracks;
    item.hidden = !hasEnoughTracks;

    UIButton *fallbackButton = objc_getAssociatedObject(controller, &kSGQueueReshuffleButtonKey);
    fallbackButton.hidden = YES;
    return YES;
}

static BOOL SGViewHasOverlappingButton(UIView *view, UIView *container, UIButton *ignoreButton, CGRect candidateFrameInContainer) {
    for (UIView *subview in view.subviews) {
        if (subview == ignoreButton) continue;
        if ([subview isKindOfClass:UIButton.class] && !subview.hidden && subview.alpha > 0.01) {
            CGRect subviewFrame = [subview convertRect:subview.bounds toView:container];
            if (CGRectIntersectsRect(subviewFrame, candidateFrameInContainer)) return YES;
        }
        if (SGViewHasOverlappingButton(subview, container, ignoreButton, candidateFrameInContainer)) {
            return YES;
        }
    }
    return NO;
}

static BOOL SGControllerHasHeaderActionOverlap(UIViewController *controller, CGRect candidateFrame) {
    UIButton *reshuffleButton = objc_getAssociatedObject(controller, &kSGQueueReshuffleButtonKey);
    for (UIView *subview in controller.view.subviews) {
        if ([subview isKindOfClass:UINavigationBar.class] && !subview.hidden) {
            return YES;
        }
    }
    if (controller.navigationItem.rightBarButtonItems.count > 0 || controller.navigationItem.rightBarButtonItem != nil) {
        return YES;
    }
    if (SGViewHasOverlappingButton(controller.view, controller.view, reshuffleButton, candidateFrame)) {
        return YES;
    }
    for (UIViewController *child in controller.childViewControllers) {
        if (child.navigationItem.rightBarButtonItems.count > 0 || child.navigationItem.rightBarButtonItem != nil) {
            return YES;
        }
        if (child.isViewLoaded && SGViewHasOverlappingButton(child.view, controller.view, reshuffleButton, candidateFrame)) {
            return YES;
        }
    }
    return NO;
}

static UIButton *SGMakeQueueReshuffleButton(void) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *configuration = [UIButtonConfiguration plainButtonConfiguration];
    configuration.image = SGReshuffleSymbolImage();
    configuration.contentInsets = NSDirectionalEdgeInsetsMake(7, 8, 7, 8);
    button.configuration = configuration;
    button.tintColor = UIColor.labelColor;
    button.accessibilityLabel = @"Reshuffle upcoming tracks";
    button.accessibilityHint = @"Randomizes the upcoming context tracks without skipping the current song";
    [button addTarget:SGSharedReshuffleTarget() action:@selector(reshuffle) forControlEvents:UIControlEventTouchUpInside];
    return button;
}

%hook UIViewController
- (void)viewDidLayoutSubviews {
    %orig;
    if (!SGIsNativeQueueController((UIViewController *)self)) return;

    BOOL hasEnoughTracks = SGUpcomingTrackCount(SGKaraokePlayer()) >= 2;
    if (SGInstallReshuffleInNavBar((UIViewController *)self, hasEnoughTracks)) {
        return;
    }

    UIButton *button = objc_getAssociatedObject(self, &kSGQueueReshuffleButtonKey);
    if (!button) {
        button = SGMakeQueueReshuffleButton();
        objc_setAssociatedObject(self, &kSGQueueReshuffleButtonKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self.view addSubview:button];
    }

    CGFloat top = self.view.safeAreaInsets.top;
    CGFloat width = 36;
    CGRect frame = CGRectMake(MAX(12, self.view.bounds.size.width - width - 16),
                              top + 4, width, 36);
    button.frame = frame;
    BOOL collides = SGControllerHasHeaderActionOverlap((UIViewController *)self, frame);
    button.hidden = !hasEnoughTracks || collides;
}
%end

%ctor {
    %init;
}
