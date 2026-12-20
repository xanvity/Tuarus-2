#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Pages.h"
#import "Settings/SGPageStyle.h"

extern void SGAdoptFonts(UIView *source, UIView *target);
extern void SGShowPage(UIViewController *host, UIViewController *page);

static const CGFloat kDrawerRowHeight = 56;
static char kDrawerInsetKey, kDrawerRowKey, kDrawerGlassKey;
static __weak UIView *sg_drawerRoot;

@interface SGDrawerSettingsRow : UIControl
@property (nonatomic) BOOL drawer;
@end

@implementation SGDrawerSettingsRow {
    UIImageView *_icon;
    UILabel *_title;
    UIImageView *_chevron;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _icon = SGSymbolView(@"drop.fill", 17, UIImageSymbolWeightSemibold, 24);
    _title = [UILabel new];
    _title.text = @"Taurus";
    _title.textColor = UIColor.labelColor;
    _icon.tintColor = UIColor.whiteColor;
    _chevron = SGSymbolView(@"chevron.right", 11, UIImageSymbolWeightSemibold, 12);
    _chevron.tintColor = UIColor.tertiaryLabelColor;
    UIView *iconPlate = [[UIView alloc] initWithFrame:CGRectZero];
    iconPlate.tag = 72601;
    iconPlate.layer.cornerRadius = 9;
    iconPlate.layer.borderWidth = 0.8;
    iconPlate.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.42].CGColor;
    iconPlate.layer.shadowColor = SGAquaColor().CGColor;
    iconPlate.layer.shadowOpacity = 0.32;
    iconPlate.layer.shadowRadius = 5;
    iconPlate.layer.shadowOffset = CGSizeMake(0, 2);
    CAGradientLayer *plateGradient = SGAquaGradient(CGRectMake(0, 0, 30, 30));
    plateGradient.name = @"TaurusAquaIconGradient";
    [iconPlate.layer insertSublayer:plateGradient atIndex:0];
    [self addSubview:iconPlate];
    for (UIView *v in @[_icon, _title, _chevron]) [self addSubview:v];
    [self addTarget:self action:@selector(openDrawerSettings) forControlEvents:UIControlEventTouchUpInside];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (@available(iOS 26.0, *)) {
        UIVisualEffectView *glass = SGGlassFor(self, &kDrawerGlassKey);
        glass.frame = CGRectInset(self.bounds, 4, 4);
        SGShapeGlass(glass, 16, NO);
        if (glass.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    }
    _title.font = [UIFont systemFontOfSize:17 weight:UIFontWeightRegular];
    _title.textColor = UIColor.labelColor;
    _icon.tintColor = UIColor.whiteColor;
    CGFloat width = self.bounds.size.width, height = self.bounds.size.height, lead = self.drawer ? 4 : 0;
    UIView *iconPlate = [self viewWithTag:72601];
    iconPlate.frame = CGRectMake(9 + lead, (height - 30) / 2, 30, 30);
    for (CALayer *layer in iconPlate.layer.sublayers) {
        if ([layer.name isEqualToString:@"TaurusAquaIconGradient"]) layer.frame = iconPlate.bounds;
    }
    _icon.frame = CGRectMake(12 + lead, (height - 24) / 2, 24, 24);
    _title.frame = CGRectMake(49 + lead, 0, width - 97, height);
    _chevron.frame = CGRectMake(width - 24, (height - 12) / 2, 12, 12);
    _chevron.hidden = self.drawer;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.5 : 1;
}

static UINavigationController *sgDrawerNavigationIn(UIViewController *page) {
    if ([page isKindOfClass:UINavigationController.class]) return (UINavigationController *)page;
    for (UIViewController *child in page.childViewControllers) {
        UINavigationController *found = sgDrawerNavigationIn(child);
        if (found) return found;
    }
    return nil;
}

- (void)openDrawerSettings {
    UIViewController *owner = nil;
    for (UIResponder *r = self; r && !owner; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) owner = (UIViewController *)r;
    }
    UIViewController *presenting = self.drawer ? owner.presentingViewController : nil;
    UIViewController *page = SGModSettingsPage();
    if (presenting) {
        [presenting dismissViewControllerAnimated:YES completion:^{
            SGShowPage(sgDrawerNavigationIn(presenting).topViewController ?: presenting, page);
        }];
        return;
    }
    SGShowPage(owner, page);
}
@end

static UIViewController *sgDrawerSettingsListIn(UIViewController *page, Class kind) {
    if ([page isKindOfClass:kind]) return page;
    for (UIViewController *child in page.childViewControllers) {
        UIViewController *found = sgDrawerSettingsListIn(child, kind);
        if (found) return found;
    }
    return nil;
}

static void sgDrawerFindCollections(UIView *view, NSMutableArray<UICollectionView *> *results) {
    if (!view) return;
    if ([view isKindOfClass:UICollectionView.class]) {
        [results addObject:(UICollectionView *)view];
        return;
    }
    for (UIView *child in view.subviews) {
        sgDrawerFindCollections(child, results);
    }
}

static BOOL sgDrawerIsSettingsRoot(UIViewController *list) {
    for (UIViewController *page in list.navigationController.viewControllers) {
        UIViewController *found = sgDrawerSettingsListIn(page, list.class);
        if (found) return found == list;
    }
    return YES;
}

static void sgDrawerPlaceRow(UICollectionView *list, SGDrawerSettingsRow *row) {
    if (!list || !row) return;
    SGAdoptFonts(list, row);
    CGFloat bottom = MAX(list.contentSize.height, list.collectionViewLayout.collectionViewContentSize.height);
    row.hidden = !row.drawer && bottom <= 0;
    row.frame = CGRectMake(0, row.drawer ? -kDrawerRowHeight : bottom, list.bounds.size.width, kDrawerRowHeight);
    [list bringSubviewToFront:row];

    NSValue *baseValue = objc_getAssociatedObject(list, &kDrawerInsetKey);
    if (!baseValue) {
        baseValue = [NSValue valueWithUIEdgeInsets:list.contentInset];
        objc_setAssociatedObject(list, &kDrawerInsetKey, baseValue, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIEdgeInsets target = baseValue.UIEdgeInsetsValue;
    if (row.drawer) target.top += kDrawerRowHeight;
    else target.bottom += kDrawerRowHeight;
    if (!UIEdgeInsetsEqualToEdgeInsets(list.contentInset, target)) {
        list.contentInset = target;
    }
}

static SGDrawerSettingsRow *sgDrawerEnsureRow(UICollectionView *list) {
    SGDrawerSettingsRow *row = objc_getAssociatedObject(list, &kDrawerRowKey);
    if (!row) {
        row = [[SGDrawerSettingsRow alloc] initWithFrame:CGRectZero];
        row.drawer = YES;
        objc_setAssociatedObject(list, &kDrawerRowKey, row, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (row.superview != list) [list addSubview:row];
    return row;
}

%hook _TtC21Settings_PlatformImpl26SettingsListViewController
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *controller = (UIViewController *)self;
    BOOL root = sgDrawerIsSettingsRoot(controller);
    NSMutableArray<UICollectionView *> *collections = [NSMutableArray array];
    sgDrawerFindCollections(controller.view, collections);

    for (UICollectionView *list in collections) {
        SGDrawerSettingsRow *row = objc_getAssociatedObject(list, &kDrawerRowKey);
        if (!root) {
            [row removeFromSuperview];
            objc_setAssociatedObject(list, &kDrawerRowKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(list, &kDrawerInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            continue;
        }
        if (!row) {
            row = [[SGDrawerSettingsRow alloc] initWithFrame:CGRectZero];
            objc_setAssociatedObject(list, &kDrawerRowKey, row, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (row.superview != list) [list addSubview:row];
        sgDrawerPlaceRow(list, row);
    }
}
%end

%hook _TtC23SideDrawer_ListPageImpl18ListViewController
- (void)viewDidLayoutSubviews {
    %orig;
    sg_drawerRoot = ((UIViewController *)self).view;
    SGForEachView(sg_drawerRoot, ^(UIView *view) {
        if (![view isKindOfClass:UICollectionView.class]) return;
        if (![NSStringFromClass(view.class) containsString:@"SideDrawerListCollectionView"]) return;
        sgDrawerEnsureRow((UICollectionView *)view);
    });
}
%end

%hook UICollectionView
- (void)layoutSubviews {
    %orig;
    SGDrawerSettingsRow *row = objc_getAssociatedObject(self, &kDrawerRowKey);
    BOOL drawerList = [NSStringFromClass(self.class) containsString:@"SideDrawerListCollectionView"];
    if (!row && drawerList) row = sgDrawerEnsureRow(self);
    if (row && row.superview != self) [self addSubview:row];
    if (row) sgDrawerPlaceRow(self, row);
}
%end
