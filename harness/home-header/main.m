#import <UIKit/UIKit.h>
#import <os/log.h>
#import "Core/SGCore.h"
#import "Core/SGHomeKeys.h"
#import "Redesigned/Home/Home.h"

// Match the Spotify runtime classes used by HomeHeader.x and HomeGradient.x.
@interface _TtC16Home_CarouselKit29TouchCancellingCollectionView : UICollectionView @end
@implementation _TtC16Home_CarouselKit29TouchCancellingCollectionView @end

@interface MockHomeHeaderElement : UIView @end
@implementation MockHomeHeaderElement @end
@interface MockHomeHeaderView : UIView @end
@implementation MockHomeHeaderView @end
@interface MockHomeHeaderScrim : UIView @end
@implementation MockHomeHeaderScrim @end

@interface _TtC16Home_EvoPageImpl33EvoLoadableResourceViewController : UIViewController @end
@implementation _TtC16Home_EvoPageImpl33EvoLoadableResourceViewController @end

@interface _TtC19Home_FunkisPageImpl20FunkisViewController : UIViewController @end
@implementation _TtC19Home_FunkisPageImpl20FunkisViewController
- (void)viewDidLayoutSubviews { [super viewDidLayoutSubviews]; }
@end

BOOL SGRHomeGlassStyle(void) { return SGFlag(SGRKeyHomeGlass, YES); }
double SGRHomeProbeBegin(void) { return 0; }
void SGRHomeProbeEnd(SGRHomeProbe probe, double began) {}
void SGRNavbarSetProfilePhotoVisible(UIView *face) {}

@interface HeaderTestDelegate : UIResponder <UIApplicationDelegate, UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation HeaderTestDelegate
- (UISceneConfiguration *)application:(UIApplication *)app configurationForConnectingSceneSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    UISceneConfiguration *configuration = [[UISceneConfiguration alloc] initWithName:nil sessionRole:session.role];
    configuration.delegateClass = self.class;
    return configuration;
}

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];

    // Spotify's page controller owns the header. The feed is a separate child controller,
    // not a collection view inserted directly into FunkisViewController.view.
    _TtC19Home_FunkisPageImpl20FunkisViewController *page =
        [_TtC19Home_FunkisPageImpl20FunkisViewController new];
    page.view.backgroundColor = UIColor.blackColor;

    _TtC16Home_EvoPageImpl33EvoLoadableResourceViewController *feed =
        [_TtC16Home_EvoPageImpl33EvoLoadableResourceViewController new];
    [page addChildViewController:feed];
    feed.view.frame = page.view.bounds;
    feed.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [page.view addSubview:feed.view];
    [feed didMoveToParentViewController:page];

    UICollectionView *list = [[_TtC16Home_CarouselKit29TouchCancellingCollectionView alloc]
        initWithFrame:feed.view.bounds collectionViewLayout:[UICollectionViewFlowLayout new]];
    list.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    list.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    list.contentInset = UIEdgeInsetsMake(112, 0, 0, 0);
    [feed.view addSubview:list];

    // The Home header remains on the parent page, independent of the feed controller.
    UIView *element = [MockHomeHeaderElement new];
    UIView *header = [MockHomeHeaderView new];
    UIStackView *stack = [UIStackView new];
    stack.distribution = UIStackViewDistributionFill;
    UIView *pills = [UIView new];
    [stack addArrangedSubview:pills];
    [header addSubview:stack];
    [element addSubview:header];
    [page.view addSubview:element];

    self.window.rootViewController = page;
    [self.window makeKeyAndVisible];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        NSCAssert(feed.parentViewController == page && feed.view.superview == page.view,
                  @"The personalized feed must remain in its own child controller");
        NSCAssert(list.superview == feed.view && ![list.superview isKindOfClass:UICollectionView.class],
                  @"The Home feed list must be hosted by the Evo child, not the header controller");
        NSCAssert(fabs(list.contentInset.top - 112.0) < 0.5,
                  @"The feed's original 112pt header inset must be retained");

        // First layout: Spotify may create the header before assigning its final dimensions.
        header.frame = CGRectZero;
        stack.frame = CGRectZero;
        [page viewDidLayoutSubviews];
        UILabel *title = nil;
        for (UIView *v in header.subviews) if ([v isKindOfClass:UILabel.class]) title = (UILabel *)v;
        NSCAssert(title != nil && title.bounds.size.width == 0, @"Reproduce the zero-width first pass");

        element.frame = CGRectMake(0, 62, 402, 50);
        header.frame = element.bounds;
        stack.frame = CGRectMake(0, 8, 402, 34);
        [stack setNeedsLayout];
        [stack layoutIfNeeded];
        NSCAssert(title.text.length && title.frame.size.width > 300 && title.frame.origin.y >= 0,
                  @"Home title must recover on the stack's pass alone");

        // Spotify's current side-drawer control is identified by its identifier, not its old class.
        UIView *face = [UIView new];
        face.accessibilityIdentifier = @"Components.UI.SideDrawerButton";
        face.translatesAutoresizingMaskIntoConstraints = NO;
        [face.widthAnchor constraintEqualToConstant:32].active = YES;
        [face.heightAnchor constraintEqualToConstant:34].active = YES;
        [stack insertArrangedSubview:face atIndex:0];
        [stack setNeedsLayout];
        [stack layoutIfNeeded];
        NSCAssert(title.frame.size.width > 0 && CGRectGetMinX(title.frame) >= CGRectGetMaxX(face.frame),
                  @"Home title must begin after the late-arriving profile control");

        header.frame = CGRectMake(0, 0, 320, 50);
        stack.frame = CGRectMake(0, 8, 320, 34);
        [stack setNeedsLayout];
        [stack layoutIfNeeded];
        NSCAssert(title.frame.size.width > 0 && CGRectGetMinX(title.frame) >= CGRectGetMaxX(face.frame),
                  @"Home title must follow a later width change");

        BOOL glass = SGRHomeGlassStyle();
        // UIScrollView's resting offset is -adjustedContentInset.top, not zero.
        [list setContentOffset:CGPointMake(0, -112)];
        [list layoutSubviews];
        NSCAssert(title.alpha > 0.99, @"Home title must be visible at the feed's true top position");

        [list setContentOffset:CGPointMake(0, 8)];
        [list layoutSubviews];
        NSCAssert(glass ? title.alpha < 0.01 : title.alpha > 0.99,
                  @"Home glass scroll must fade the title; Home page off must leave it visible");

        [list setContentOffset:CGPointMake(0, -112)];
        [list layoutSubviews];
        NSCAssert(title.alpha > 0.99, @"Home title must return when the feed scrolls to its true top");

        os_log(OS_LOG_DEFAULT,
               "[header-test] PASS: Home page %{public}s; separate Evo feed controller, 112pt inset, zero-width recovery, current profile identifier, width change, scroll",
               glass ? "on" : "off");
    });
}
@end

__attribute__((constructor(101))) static void defaults(void) {
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"spotifyglass.redesign"];
    [NSUserDefaults.standardUserDefaults setBool:NO forKey:SGKeyHomeShowFilters];
    [NSUserDefaults.standardUserDefaults setBool:![NSProcessInfo.processInfo.arguments containsObject:@"home-off"]
        forKey:SGRKeyHomeGlass];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(HeaderTestDelegate.class));
    }
}
