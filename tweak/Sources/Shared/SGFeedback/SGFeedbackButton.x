#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "SGFeedbackPage.h"

@interface SGFeedbackPillHost : NSObject
@property (nonatomic, strong) UIVisualEffectView *pillView;
@property (nonatomic, strong) NSLayoutConstraint *topConstraint;
@property (nonatomic, weak) UIViewController *hostVC;
@property (nonatomic, weak) UIScrollView *trackedScrollView;
@property (nonatomic, strong) CADisplayLink *scrollLink;
@property (nonatomic, assign) BOOL isHiddenForScroll;
@end

@implementation SGFeedbackPillHost

+ (instancetype)shared {
    static SGFeedbackPillHost *inst;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [SGFeedbackPillHost new];
    });
    return inst;
}

- (void)attachToWindow:(UIWindow *)window {
    if (!window) return;
    if (!self.pillView) {
        UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
        UIVisualEffectView *glass = [[UIVisualEffectView alloc] initWithEffect:blur];
        // Do not flash the global feedback pill while Spotify is still presenting its launch UI.
        glass.hidden = YES;
        glass.alpha = 0.0;
        glass.layer.cornerRadius = 15.0;
        glass.layer.cornerCurve = kCACornerCurveContinuous;
        glass.clipsToBounds = YES;
        glass.layer.borderWidth = 0.6;
        glass.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
        glass.translatesAutoresizingMaskIntoConstraints = NO;

        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        UIImageSymbolConfiguration *symCfg = [UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightSemibold];
        UIImage *icon = [UIImage systemImageNamed:@"ladybug.fill" withConfiguration:symCfg];
        [btn setImage:icon forState:UIControlStateNormal];
        [btn setTitle:@" Feedback" forState:UIControlStateNormal];
        btn.tintColor = UIColor.whiteColor;
        [btn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        btn.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
        btn.translatesAutoresizingMaskIntoConstraints = NO;
        [btn addTarget:self action:@selector(openFeedback) forControlEvents:UIControlEventTouchUpInside];

        [glass.contentView addSubview:btn];
        [NSLayoutConstraint activateConstraints:@[
            [btn.topAnchor constraintEqualToAnchor:glass.contentView.topAnchor],
            [btn.bottomAnchor constraintEqualToAnchor:glass.contentView.bottomAnchor],
            [btn.leadingAnchor constraintEqualToAnchor:glass.contentView.leadingAnchor constant:11.0],
            [btn.trailingAnchor constraintEqualToAnchor:glass.contentView.trailingAnchor constant:-12.0],
        ]];

        self.pillView = glass;
    }

    if (self.pillView.superview != window) {
        self.pillView.hidden = YES;
        self.pillView.alpha = 0.0;
        [self.pillView removeFromSuperview];
        [window addSubview:self.pillView];
        self.topConstraint = [self.pillView.topAnchor constraintEqualToAnchor:window.topAnchor constant:44.0];
        [NSLayoutConstraint activateConstraints:@[
            self.topConstraint,
            [self.pillView.trailingAnchor constraintEqualToAnchor:window.trailingAnchor constant:-16.0],
            [self.pillView.heightAnchor constraintEqualToConstant:30.0],
        ]];
    } else {
        self.topConstraint.constant = 44.0;
    }

    [window bringSubviewToFront:self.pillView];
    [self startScrollMonitorInWindow:window];
}

- (void)startScrollMonitorInWindow:(UIWindow *)window {
    if (!self.scrollLink) {
        self.scrollLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(checkScrollAndVisibility)];
        self.scrollLink.preferredFramesPerSecond = 20;
        [self.scrollLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
    self.trackedScrollView = [self findPrimaryScrollViewInView:window];
}

- (UIScrollView *)findPrimaryScrollViewInView:(UIView *)root {
    UIScrollView *best = nil;
    CGFloat bestArea = 0;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    while (queue.count > 0) {
        UIView *v = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if ([v isKindOfClass:[UIScrollView class]] && !v.hidden && v.alpha > 0.05) {
            UIScrollView *sv = (UIScrollView *)v;
            if (sv.contentSize.height > sv.bounds.size.height + 40.0) {
                CGFloat area = sv.bounds.size.width * sv.bounds.size.height;
                if (area > bestArea) {
                    bestArea = area;
                    best = sv;
                }
            }
        }
        [queue addObjectsFromArray:v.subviews];
    }
    return best;
}

- (BOOL)hasHomeHeaderInView:(UIView *)root {
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    while (queue.count > 0) {
        UIView *v = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (v.hidden || v.alpha < 0.05) continue;
        if ([v isKindOfClass:[UILabel class]]) {
            UILabel *lbl = (UILabel *)v;
            if ([lbl.text isEqualToString:@"Home"]) {
                CGRect r = [lbl convertRect:lbl.bounds toView:root];
                if (r.origin.y >= 0 && r.origin.y < 220.0) {
                    return YES;
                }
            }
        }
        [queue addObjectsFromArray:v.subviews];
    }
    return NO;
}

- (BOOL)isHomeSelectedInRoot:(UIViewController *)root window:(UIWindow *)win {
    UIViewController *cur = root;
    while (cur) {
        if (cur.presentedViewController) return NO;
        if ([cur isKindOfClass:[UITabBarController class]]) {
            UITabBarController *tab = (UITabBarController *)cur;
            if (tab.selectedIndex != 0) return NO;
            cur = tab.selectedViewController;
        } else if ([cur isKindOfClass:[UINavigationController class]]) {
            UINavigationController *nav = (UINavigationController *)cur;
            if (nav.viewControllers.count > 1) return NO;
            cur = nav.topViewController;
        } else {
            break;
        }
    }
    return [self hasHomeHeaderInView:win];
}

- (void)checkScrollAndVisibility {
    UIWindow *win = self.pillView.window;
    if (!win) return;

    BOOL onHomeRoot = [self isHomeSelectedInRoot:win.rootViewController window:win];
    if (!onHomeRoot) {
        self.pillView.hidden = YES;
        self.pillView.userInteractionEnabled = NO;
        return;
    }

    if (!self.trackedScrollView || !self.trackedScrollView.window) {
        self.trackedScrollView = [self findPrimaryScrollViewInView:win];
    }

    CGFloat offsetY = 0;
    if (self.trackedScrollView) {
        offsetY = self.trackedScrollView.contentOffset.y + self.trackedScrollView.adjustedContentInset.top;
    }

    BOOL shouldHide = (offsetY > 14.0);
    if (shouldHide != self.isHiddenForScroll || self.pillView.hidden) {
        self.isHiddenForScroll = shouldHide;
        self.pillView.hidden = NO;
        self.pillView.userInteractionEnabled = !shouldHide;
        [UIView animateWithDuration:0.18 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
            self.pillView.alpha = shouldHide ? 0.0 : 1.0;
        } completion:^(BOOL finished) {
            if (self.isHiddenForScroll) {
                self.pillView.hidden = YES;
            }
        }];
    }
}

- (UIViewController *)topViewController {
    UIWindow *win = self.pillView.window;
    UIViewController *top = win.rootViewController;
    while (top.presentedViewController) {
        top = top.presentedViewController;
    }
    return top;
}

- (void)openFeedback {
    UIViewController *top = [self topViewController];
    if (!top || [top isKindOfClass:[SGFeedbackPage class]]) return;
    SGFeedbackPage *page = [SGFeedbackPage new];
    page.modalPresentationStyle = UIModalPresentationPageSheet;
    [top presentViewController:page animated:YES completion:nil];
}

@end

%hook UIWindow
- (void)makeKeyAndVisible {
    %orig;
    if (self.windowLevel == UIWindowLevelNormal) {
        [[SGFeedbackPillHost shared] attachToWindow:self];
    }
}
%end