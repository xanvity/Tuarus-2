#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "Diagnostics.h"

@interface UIView (SGInspectPrivate)
- (NSString *)recursiveDescription;
@end

@interface SGInspectTapTarget : NSObject
- (void)handleTap:(UITapGestureRecognizer *)tap;
- (void)handlePan:(UIPanGestureRecognizer *)pan;
@end

@interface SGInspectGestureDelegate : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIView *panel;
@end

@implementation SGInspectGestureDelegate
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    UIView *panel = self.panel;
    if (!panel) return YES;
    CGPoint point = [touch locationInView:panel];
    if (CGRectContainsPoint(panel.bounds, point)) return NO;
    return YES;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}
@end

static __weak UIView *sg_inspectedView;
static __weak UIWindow *sg_inspectWindow;
static UIView *sg_inspectPanel;
static UITextView *sg_inspectText;
static UIButton *sg_inspectSelectButton;
static NSMutableArray<UITapGestureRecognizer *> *sg_inspectTaps;
static UIPanGestureRecognizer *sg_inspectPan;
static CGPoint sg_inspectPanOrigin;
static SGInspectGestureDelegate *sg_inspectDelegate;
static NSTimer *sg_inspectRefreshTimer;
static id sg_inspectTapTarget;
static BOOL sg_inspectSelecting;
static UIView *sg_inspectHighlight;
static NSString *sg_inspectOverrideText;

static NSString *SGInspectBool(BOOL value) { return value ? @"YES" : @"NO"; }

static NSArray<UIWindow *> *SGInspectForegroundWindows(void) {
    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UISceneActivationState state = scene.activationState;
        if (state != UISceneActivationStateForegroundActive && state != UISceneActivationStateForegroundInactive) continue;
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
            if (!candidate.hidden && candidate.alpha > 0.01) [windows addObject:candidate];
        }
    }
    [windows sortUsingComparator:^NSComparisonResult(UIWindow *a, UIWindow *b) {
        if (a.windowLevel != b.windowLevel) return a.windowLevel < b.windowLevel ? NSOrderedAscending : NSOrderedDescending;
        if (a.isKeyWindow != b.isKeyWindow) return a.isKeyWindow ? NSOrderedDescending : NSOrderedAscending;
        return NSOrderedSame;
    }];
    return windows;
}

static void SGInspectUpdateHighlight(UIView *view) {
    UIWindow *panelWindow = sg_inspectPanel.window;
    if (!view || !view.window || !panelWindow || view == sg_inspectPanel || [view isDescendantOfView:sg_inspectPanel]) {
        sg_inspectHighlight.hidden = YES;
        return;
    }
    if (!sg_inspectHighlight) {
        sg_inspectHighlight = [UIView new];
        sg_inspectHighlight.userInteractionEnabled = NO;
        sg_inspectHighlight.layer.borderWidth = 2.0;
        sg_inspectHighlight.layer.borderColor = UIColor.systemCyanColor.CGColor;
        sg_inspectHighlight.backgroundColor = [UIColor.systemCyanColor colorWithAlphaComponent:0.12];
        sg_inspectHighlight.layer.cornerRadius = 6.0;
    }
    if (sg_inspectHighlight.superview != panelWindow) {
        [panelWindow addSubview:sg_inspectHighlight];
    }
    [panelWindow bringSubviewToFront:sg_inspectHighlight];
    if (sg_inspectPanel.superview == panelWindow) {
        [panelWindow bringSubviewToFront:sg_inspectPanel];
    }
    CGRect rect = [view convertRect:view.bounds toView:panelWindow];
    if (CGRectIsEmpty(rect) || CGRectIsNull(rect)) {
        sg_inspectHighlight.hidden = YES;
        return;
    }
    sg_inspectHighlight.hidden = NO;
    sg_inspectHighlight.frame = rect;
}

static NSString *SGInspectLayerDescription(CALayer *layer) {
    if (!layer) return @"No layer";
    NSMutableArray *parts = [NSMutableArray array];
    [parts addObject:[NSString stringWithFormat:@"class: %@", NSStringFromClass(layer.class)]];
    [parts addObject:[NSString stringWithFormat:@"frame: %@", NSStringFromCGRect(layer.frame)]];
    [parts addObject:[NSString stringWithFormat:@"bounds: %@", NSStringFromCGRect(layer.bounds)]];
    [parts addObject:[NSString stringWithFormat:@"hidden: %@", SGInspectBool(layer.hidden)]];
    [parts addObject:[NSString stringWithFormat:@"opacity: %.3f", layer.opacity]];
    [parts addObject:[NSString stringWithFormat:@"zPosition: %.2f", layer.zPosition]];
    [parts addObject:[NSString stringWithFormat:@"masksToBounds: %@", SGInspectBool(layer.masksToBounds)]];
    [parts addObject:[NSString stringWithFormat:@"cornerRadius: %.2f", layer.cornerRadius]];
    [parts addObject:[NSString stringWithFormat:@"sublayers: %lu", (unsigned long)layer.sublayers.count]];
    if ([layer isKindOfClass:CAShapeLayer.class]) {
        CAShapeLayer *shape = (CAShapeLayer *)layer;
        [parts addObject:[NSString stringWithFormat:@"shape path: %@", shape.path ? @"PRESENT" : @"MISSING"]];
        if (shape.path) [parts addObject:[NSString stringWithFormat:@"path bounds: %@", NSStringFromCGRect(CGPathGetBoundingBox(shape.path))]];
        [parts addObject:[NSString stringWithFormat:@"strokeColor: %@", shape.strokeColor ? @"PRESENT" : @"nil"]];
        [parts addObject:[NSString stringWithFormat:@"fillColor: %@", shape.fillColor ? @"PRESENT" : @"nil"]];
        [parts addObject:[NSString stringWithFormat:@"lineWidth: %.2f", shape.lineWidth]];
    }
    return [parts componentsJoinedByString:@"\n"];
}

static void SGInspectAppendLayerTree(CALayer *layer, NSUInteger depth, NSMutableString *out) {
    if (!layer || depth > 8) return;
    [out appendFormat:@"%*s%@ frame=%@ hidden=%@ opacity=%.2f",
        (int)(depth * 2), "", NSStringFromClass(layer.class), NSStringFromCGRect(layer.frame),
        SGInspectBool(layer.hidden), layer.opacity];
    if ([layer isKindOfClass:CAShapeLayer.class]) {
        CAShapeLayer *shape = (CAShapeLayer *)layer;
        [out appendFormat:@" path=%@", shape.path ? @"PRESENT" : @"MISSING"];
        if (shape.path) [out appendFormat:@" pathBounds=%@", NSStringFromCGRect(CGPathGetBoundingBox(shape.path))];
    }
    [out appendString:@"\n"];
    NSUInteger count = MIN(layer.sublayers.count, (NSUInteger)80);
    for (NSUInteger i = 0; i < count; i++) SGInspectAppendLayerTree(layer.sublayers[i], depth + 1, out);
    if (layer.sublayers.count > count) [out appendFormat:@"%*s… %lu more layers omitted\n", (int)((depth + 1) * 2), "", (unsigned long)(layer.sublayers.count - count)];
}

static NSString *SGInspectViewDescription(UIView *view) {
    if (!view) return @"No view selected.";
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"SELECTED ELEMENT\n%@\n", NSStringFromClass(view.class)];
    [out appendFormat:@"address: %p\n", view];
    [out appendFormat:@"frame: %@\nbounds: %@\ncenter: %@\n", NSStringFromCGRect(view.frame), NSStringFromCGRect(view.bounds), NSStringFromCGPoint(view.center)];
    [out appendFormat:@"hidden: %@\nalpha: %.3f\nuserInteractionEnabled: %@\nopaque: %@\nclipsToBounds: %@\n", SGInspectBool(view.hidden), view.alpha, SGInspectBool(view.userInteractionEnabled), SGInspectBool(view.opaque), SGInspectBool(view.clipsToBounds)];
    [out appendFormat:@"window attached: %@\nwindow class: %@\n", SGInspectBool(view.window != nil), view.window ? NSStringFromClass(view.window.class) : @"nil"];
    [out appendFormat:@"constraints: %lu\nsubviews: %lu\naccessibilityIdentifier: %@\naccessibilityLabel: %@\n", (unsigned long)view.constraints.count, (unsigned long)view.subviews.count, view.accessibilityIdentifier ?: @"(none)", view.accessibilityLabel ?: @"(none)"];
    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        [out appendFormat:@"label text: %@\nfont: %@\ntext color: %@\n", label.text ?: @"(nil)", label.font, label.textColor];
    } else if ([view isKindOfClass:UIButton.class]) {
        UIButton *button = (UIButton *)view;
        [out appendFormat:@"button title: %@\n", [button titleForState:UIControlStateNormal] ?: @"(nil)"];
    } else if ([view isKindOfClass:UIImageView.class]) {
        UIImageView *imageView = (UIImageView *)view;
        [out appendFormat:@"image: %@\nimage size: %@\n", imageView.image ? @"PRESENT" : @"nil", imageView.image ? NSStringFromCGSize(imageView.image.size) : @"(none)"];
    }

    [out appendString:@"\nANCESTOR HIERARCHY (selected → root)\n"];
    UIView *node = view;
    NSUInteger depth = 0;
    while (node && depth < 14) {
        [out appendFormat:@"%*s%@ frame=%@ hidden=%@ alpha=%.2f window=%@\n", (int)(depth * 2), "", NSStringFromClass(node.class), NSStringFromCGRect(node.frame), SGInspectBool(node.hidden), node.alpha, node.window ? @"YES" : @"NO"];
        node = node.superview;
        depth++;
    }

    [out appendString:@"\nDIRECT CHILDREN\n"];
    NSUInteger count = MIN(view.subviews.count, (NSUInteger)60);
    for (NSUInteger i = 0; i < count; i++) {
        UIView *child = view.subviews[i];
        [out appendFormat:@"%lu. %@ frame=%@ hidden=%@ alpha=%.2f\n", (unsigned long)i, NSStringFromClass(child.class), NSStringFromCGRect(child.frame), SGInspectBool(child.hidden), child.alpha];
    }
    if (view.subviews.count > count) [out appendFormat:@"… %lu more children omitted\n", (unsigned long)(view.subviews.count - count)];
    [out appendString:@"\nSELECTED LAYER PROPERTIES\n"];
    [out appendString:SGInspectLayerDescription(view.layer)];
    [out appendString:@"\n\nRECURSIVE LAYER TREE\n"];
    SGInspectAppendLayerTree(view.layer, 0, out);
    NSString *concertPipeline = SGRPlayerVisualiserDiagnostics();
    if (concertPipeline.length) {
        [out appendString:@"\n\n===== LIVE AI CONCERT / NOVA PIPELINE =====\n"];
        [out appendString:concertPipeline];
    }
    [out appendString:@"\nReview visible text before sharing this report."];
    return out;
}

static void SGInspectFindTabBarViews(UIView *view, NSMutableArray<UIView *> *results) {
    if (!view || view == sg_inspectPanel || view == sg_inspectHighlight) return;
    NSString *name = NSStringFromClass(view.class);
    if ([view isKindOfClass:UITabBar.class] || [name containsString:@"TabBarHost"] || [name containsString:@"TabBarView"]) {
        [results addObject:view];
    }
    for (UIView *sub in view.subviews) SGInspectFindTabBarViews(sub, results);
}

static void SGInspectDumpTabBarTapped(void) {
    NSMutableArray<UIView *> *matches = [NSMutableArray array];
    for (UIWindow *window in SGInspectForegroundWindows()) {
        SGInspectFindTabBarViews(window, matches);
    }
    NSMutableString *out = [NSMutableString stringWithFormat:@"TAB BAR DUMP (%lu matches)\n\n", (unsigned long)matches.count];
    for (UIView *v in matches) {
        [out appendFormat:@"%@ frame=%@ hidden=%@ alpha=%.2f subviews=%lu\n",
            NSStringFromClass(v.class), NSStringFromCGRect(v.frame), SGInspectBool(v.hidden), v.alpha, (unsigned long)v.subviews.count];
        if ([v respondsToSelector:@selector(recursiveDescription)]) {
            [out appendString:[v recursiveDescription]];
            [out appendString:@"\n\n"];
        }
    }
    if (!matches.count) {
        [out appendString:@"No UITabBar / TabBarHost / TabBarView found in foreground windows.\n"];
    }
    sg_inspectOverrideText = out;
    sg_inspectedView = matches.firstObject;
    SGInspectUpdateHighlight(sg_inspectedView);
    sg_inspectText.text = out;
    UIPasteboard.generalPasteboard.string = out;
    UILabel *status = (UILabel *)[sg_inspectPanel viewWithTag:9207];
    status.text = @"Tab bar dump copied to clipboard.";
}

static void SGInspectRefresh(void) {
    if (!sg_inspectText) return;
    if (sg_inspectOverrideText.length) {
        sg_inspectText.text = sg_inspectOverrideText;
        SGInspectUpdateHighlight(sg_inspectedView);
        return;
    }
    UIView *view = sg_inspectedView;
    if (!view) {
        SGInspectUpdateHighlight(nil);
        sg_inspectText.text = sg_inspectSelecting ? @"Tap an interface element to inspect it." : @"Inspector ready. Enable Select, then tap an element.";
        return;
    }
    SGInspectUpdateHighlight(view);
    sg_inspectText.text = SGInspectViewDescription(view);
}

static void SGInspectSelectTapped(void) {
    sg_inspectSelecting = !sg_inspectSelecting;
    [sg_inspectSelectButton setTitle:sg_inspectSelecting ? @"Selecting — tap element" : @"Select" forState:UIControlStateNormal];
    sg_inspectSelectButton.backgroundColor = sg_inspectSelecting ? [UIColor systemOrangeColor] : [UIColor systemGreenColor];
    if (sg_inspectSelecting) {
        sg_inspectOverrideText = nil;
        sg_inspectText.text = @"Selection is active. Tap any visible Spotify or Taurus interface element.";
    } else {
        SGInspectRefresh();
    }
}

static UIView *SGInspectDeepestViewAtPoint(UIView *root, CGPoint pointInWindow, UIWindow *window) {
    if (!root || root == sg_inspectPanel || root == sg_inspectHighlight || root.hidden || root.alpha <= 0.01 || root.window != window) return nil;
    CGPoint local = [root convertPoint:pointInWindow fromView:window];
    if (!CGRectContainsPoint(root.bounds, local)) return nil;
    for (UIView *child in root.subviews.reverseObjectEnumerator) {
        UIView *hit = SGInspectDeepestViewAtPoint(child, pointInWindow, window);
        if (hit) return hit;
    }
    return root;
}

@implementation SGInspectTapTarget
- (void)handleTap:(UITapGestureRecognizer *)tap {
    if (!sg_inspectSelecting) return;
    UIView *panel = sg_inspectPanel;
    if (!panel) return;
    CGPoint panelPt = [tap locationInView:panel];
    if (CGRectContainsPoint(panel.bounds, panelPt)) return;

    UIView *picked = nil;
    for (UIWindow *window in SGInspectForegroundWindows().reverseObjectEnumerator) {
        CGPoint point = [tap locationInView:window];
        UIView *candidate = SGInspectDeepestViewAtPoint(window, point, window);
        while (candidate && (candidate == panel || [candidate isDescendantOfView:panel] || candidate == sg_inspectHighlight)) {
            candidate = candidate.superview;
        }
        if (candidate && candidate != window) {
            picked = candidate;
            break;
        }
    }
    if (picked) {
        sg_inspectOverrideText = nil;
        sg_inspectedView = picked;
        sg_inspectSelecting = NO;
        [sg_inspectSelectButton setTitle:@"Select" forState:UIControlStateNormal];
        sg_inspectSelectButton.backgroundColor = UIColor.systemGreenColor;
        SGInspectRefresh();
    }
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIView *panel = sg_inspectPanel;
    UIView *superview = panel.superview;
    if (!panel || !superview) return;
    CGPoint translation = [pan translationInView:superview];
    if (pan.state == UIGestureRecognizerStateBegan) {
        sg_inspectPanOrigin = panel.frame.origin;
    }
    CGRect frame = panel.frame;
    frame.origin.x = sg_inspectPanOrigin.x + translation.x;
    frame.origin.y = sg_inspectPanOrigin.y + translation.y;
    CGFloat minX = 6.0;
    CGFloat maxX = MAX(minX, superview.bounds.size.width - frame.size.width - 6.0);
    CGFloat minY = superview.safeAreaInsets.top + 6.0;
    CGFloat maxY = MAX(minY, superview.bounds.size.height - superview.safeAreaInsets.bottom - frame.size.height - 6.0);
    frame.origin.x = MIN(MAX(frame.origin.x, minX), maxX);
    frame.origin.y = MIN(MAX(frame.origin.y, minY), maxY);
    panel.frame = frame;
    if (sg_inspectedView) SGInspectUpdateHighlight(sg_inspectedView);
}
@end

static void SGInspectClose(void) {
    sg_inspectSelecting = NO;
    sg_inspectOverrideText = nil;
    for (UITapGestureRecognizer *tap in sg_inspectTaps) {
        [tap.view removeGestureRecognizer:tap];
    }
    [sg_inspectTaps removeAllObjects];
    sg_inspectTaps = nil;
    [sg_inspectPan.view removeGestureRecognizer:sg_inspectPan];
    [sg_inspectHighlight removeFromSuperview];
    [sg_inspectPanel removeFromSuperview];
    sg_inspectHighlight = nil;
    sg_inspectPanel = nil;
    sg_inspectText = nil;
    sg_inspectSelectButton = nil;
    sg_inspectPan = nil;
    sg_inspectDelegate = nil;
    sg_inspectTapTarget = nil;
    sg_inspectedView = nil;
    sg_inspectWindow = nil;
    [sg_inspectRefreshTimer invalidate];
    sg_inspectRefreshTimer = nil;
}

static void SGInspectCopy(void) {
    NSString *report = sg_inspectOverrideText.length ? sg_inspectOverrideText : SGInspectViewDescription(sg_inspectedView);
    UIPasteboard.generalPasteboard.string = report ?: @"No element selected.";
    UILabel *status = (UILabel *)[sg_inspectPanel viewWithTag:9207];
    status.text = @"Report copied — review visible text before sharing.";
}

void SGInspectElementPresent(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (sg_inspectPanel) {
            [sg_inspectPanel.superview bringSubviewToFront:sg_inspectPanel];
            SGInspectRefresh();
            return;
        }
        NSArray<UIWindow *> *windows = SGInspectForegroundWindows();
        UIWindow *window = windows.lastObject;
        if (!window) return;
        sg_inspectWindow = window;

        CGFloat panelHeight = MIN(370.0, window.bounds.size.height * 0.52);
        UIView *panel = [[UIView alloc] initWithFrame:CGRectMake(10, window.bounds.size.height - panelHeight - 10, window.bounds.size.width - 20, panelHeight)];
        panel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
        panel.backgroundColor = [UIColor colorWithWhite:0.055 alpha:0.97];
        panel.layer.cornerRadius = 18;
        panel.layer.borderWidth = 1;
        panel.layer.borderColor = [UIColor colorWithWhite:0.35 alpha:1].CGColor;
        panel.clipsToBounds = YES;
        [window addSubview:panel];
        sg_inspectPanel = panel;

        UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(14, 9, panel.bounds.size.width - 56, 25)];
        title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        title.text = @"TAURUS 2  /  INSPECT ELEMENT";
        title.textColor = UIColor.whiteColor;
        title.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
        [panel addSubview:title];

        CGFloat rowY = 39, rowH = 36, gap = 6;
        CGFloat copyW = 64, dumpW = 92;
        CGFloat selectW = MAX(80, panel.bounds.size.width - 24 - copyW - dumpW - gap * 2);

        UIButton *select = [UIButton buttonWithType:UIButtonTypeSystem];
        select.frame = CGRectMake(12, rowY, selectW, rowH);
        select.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleRightMargin;
        select.backgroundColor = UIColor.systemGreenColor;
        select.layer.cornerRadius = 9;
        [select setTitleColor:UIColor.blackColor forState:UIControlStateNormal];
        [select setTitle:@"Select" forState:UIControlStateNormal];
        select.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
        [select addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) { SGInspectSelectTapped(); }] forControlEvents:UIControlEventTouchUpInside];
        [panel addSubview:select];
        sg_inspectSelectButton = select;

        UIButton *dump = [UIButton buttonWithType:UIButtonTypeSystem];
        dump.frame = CGRectMake(12 + selectW + gap, rowY, dumpW, rowH);
        dump.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        dump.backgroundColor = [UIColor colorWithWhite:0.18 alpha:1];
        dump.layer.cornerRadius = 9;
        [dump setTitleColor:UIColor.systemCyanColor forState:UIControlStateNormal];
        [dump setTitle:@"Dump TabBar" forState:UIControlStateNormal];
        dump.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
        [dump addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) { SGInspectDumpTabBarTapped(); }] forControlEvents:UIControlEventTouchUpInside];
        [panel addSubview:dump];

        UIButton *copy = [UIButton buttonWithType:UIButtonTypeSystem];
        copy.frame = CGRectMake(panel.bounds.size.width - 12 - copyW, rowY, copyW, rowH);
        copy.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        copy.backgroundColor = [UIColor colorWithWhite:0.22 alpha:1];
        copy.layer.cornerRadius = 9;
        [copy setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        [copy setTitle:@"Copy" forState:UIControlStateNormal];
        [copy addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) { SGInspectCopy(); }] forControlEvents:UIControlEventTouchUpInside];
        [panel addSubview:copy];

        UITextView *text = [[UITextView alloc] initWithFrame:CGRectMake(10, 82, panel.bounds.size.width - 20, panel.bounds.size.height - 119)];
        text.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        text.backgroundColor = [UIColor colorWithWhite:0.10 alpha:1];
        text.textColor = [UIColor colorWithWhite:0.92 alpha:1];
        text.font = [UIFont monospacedSystemFontOfSize:10.5 weight:UIFontWeightRegular];
        text.editable = NO;
        text.selectable = YES;
        text.text = @"Inspector ready. Enable Select, then tap an element.";
        text.layer.cornerRadius = 9;
        [panel addSubview:text];
        sg_inspectText = text;

        UILabel *status = [[UILabel alloc] initWithFrame:CGRectMake(12, panel.bounds.size.height - 31, panel.bounds.size.width - 24, 20)];
        status.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
        status.tag = 9207;
        status.text = @"Live properties refresh while the inspector is open.";
        status.textColor = [UIColor colorWithWhite:0.65 alpha:1];
        status.font = [UIFont systemFontOfSize:9];
        [panel addSubview:status];

        UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
        close.frame = CGRectMake(panel.bounds.size.width - 39, 7, 30, 28);
        close.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        [close setTitle:@"×" forState:UIControlStateNormal];
        [close setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        close.titleLabel.font = [UIFont systemFontOfSize:23 weight:UIFontWeightRegular];
        [close addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) { SGInspectClose(); }] forControlEvents:UIControlEventTouchUpInside];
        [panel addSubview:close];

        SGInspectTapTarget *tapTarget = [SGInspectTapTarget new];
        sg_inspectTapTarget = tapTarget;
        SGInspectGestureDelegate *delegate = [SGInspectGestureDelegate new];
        delegate.panel = panel;
        sg_inspectDelegate = delegate;

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:tapTarget action:@selector(handlePan:)];
        [panel addGestureRecognizer:pan];
        sg_inspectPan = pan;

        NSMutableArray<UITapGestureRecognizer *> *taps = [NSMutableArray arrayWithCapacity:windows.count];
        for (UIWindow *win in windows) {
            UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:tapTarget action:@selector(handleTap:)];
            tap.cancelsTouchesInView = NO;
            tap.delaysTouchesBegan = NO;
            tap.delaysTouchesEnded = NO;
            tap.delegate = sg_inspectDelegate;
            [win addGestureRecognizer:tap];
            [taps addObject:tap];
        }
        sg_inspectTaps = taps;

        sg_inspectRefreshTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *timer) {
            SGInspectRefresh();
        }];
        SGInspectRefresh();
    });
}
