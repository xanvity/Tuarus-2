#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "Diagnostics.h"

@interface SGInspectTapTarget : NSObject
- (void)handleTap:(UITapGestureRecognizer *)tap;
@end

@interface SGInspectGestureDelegate : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIView *panel;
@end

@implementation SGInspectGestureDelegate
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    UIView *panel = self.panel;
    CGPoint point = [touch locationInView:panel];
    if (panel && CGRectContainsPoint(panel.bounds, [panel convertPoint:point fromView:panel])) return NO;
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
static UITapGestureRecognizer *sg_inspectTap;
static SGInspectGestureDelegate *sg_inspectDelegate;
static NSTimer *sg_inspectRefreshTimer;
static id sg_inspectTapTarget;
static BOOL sg_inspectSelecting;

static NSString *SGInspectBool(BOOL value) { return value ? @"YES" : @"NO"; }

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
    [out appendFormat:@"\nSELECTED LAYER PROPERTIES\n%@\n", SGInspectLayerDescription(view.layer)];
    [out appendString:@"\nRECURSIVE LAYER TREE\n"];
    SGInspectAppendLayerTree(view.layer, 0, out);
    NSString *concertPipeline = SGRPlayerVisualiserDiagnostics();
    if (concertPipeline.length) {
        [out appendString:@"\n\n===== LIVE AI CONCERT / NOVA PIPELINE =====\n"];
        [out appendString:concertPipeline];
    }
    [out appendString:@"\nReview visible text before sharing this report."];
    return out;
}

static void SGInspectRefresh(void) {
    if (!sg_inspectText) return;
    UIView *view = sg_inspectedView;
    if (!view) {
        sg_inspectText.text = sg_inspectSelecting ? @"Tap an interface element to inspect it." : @"Inspector ready. Enable Select, then tap an element.";
        return;
    }
    sg_inspectText.text = SGInspectViewDescription(view);
}

static void SGInspectSelectTapped(void) {
    sg_inspectSelecting = !sg_inspectSelecting;
    [sg_inspectSelectButton setTitle:sg_inspectSelecting ? @"Selecting — tap an element" : @"Select element" forState:UIControlStateNormal];
    sg_inspectSelectButton.backgroundColor = sg_inspectSelecting ? [UIColor systemOrangeColor] : [UIColor systemGreenColor];
    if (sg_inspectSelecting) {
        sg_inspectText.text = @"Selection is active. Tap any visible Spotify or Taurus interface element. The app's normal tap action may still occur.";
    } else {
        SGInspectRefresh();
    }
}

static UIView *SGInspectDeepestViewAtPoint(UIView *root, CGPoint pointInWindow, UIWindow *window) {
    if (!root || root == sg_inspectPanel || root.hidden || root.alpha <= 0.01 || root.window != window) return nil;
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
    UIWindow *window = sg_inspectWindow;
    UIView *panel = sg_inspectPanel;
    if (!window) return;
    CGPoint point = [tap locationInView:window];
    UIView *picked = SGInspectDeepestViewAtPoint(window, point, window);
    while (picked && (picked == panel || [picked isDescendantOfView:panel])) picked = picked.superview;
    if (picked && picked != window) {
        sg_inspectedView = picked;
        sg_inspectText.text = SGInspectViewDescription(picked);
        sg_inspectSelecting = NO;
        [sg_inspectSelectButton setTitle:@"Select element" forState:UIControlStateNormal];
        sg_inspectSelectButton.backgroundColor = UIColor.systemGreenColor;
    }
}
@end

static void SGInspectClose(void) {
    sg_inspectSelecting = NO;
    [sg_inspectTap.view removeGestureRecognizer:sg_inspectTap];
    [sg_inspectPanel removeFromSuperview];
    sg_inspectPanel = nil;
    sg_inspectText = nil;
    sg_inspectSelectButton = nil;
    sg_inspectTap = nil;
    sg_inspectDelegate = nil;
    sg_inspectTapTarget = nil;
    sg_inspectedView = nil;
    sg_inspectWindow = nil;
    [sg_inspectRefreshTimer invalidate];
    sg_inspectRefreshTimer = nil;
}

static void SGInspectCopy(void) {
    NSString *report = SGInspectViewDescription(sg_inspectedView);
    UIPasteboard.generalPasteboard.string = report ?: @"No element selected.";
    UILabel *status = (UILabel *)[sg_inspectPanel viewWithTag:9207];
    status.text = @"Report copied — review visible text before sharing.";
}

void SGInspectElementPresent(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (sg_inspectPanel) {
            [sg_inspectPanel.superview bringSubviewToFront:sg_inspectPanel];
            return;
        }
        UIWindow *window = nil;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
            for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
                if (candidate.isKeyWindow && !candidate.hidden) { window = candidate; break; }
            }
            if (window) break;
        }
        if (!window) window = UIApplication.sharedApplication.keyWindow;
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

        UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(14, 9, panel.bounds.size.width - 28, 25)];
        title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        title.text = @"TAURUS 2  /  INSPECT ELEMENT";
        title.textColor = UIColor.whiteColor;
        title.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
        [panel addSubview:title];

        UIButton *select = [UIButton buttonWithType:UIButtonTypeSystem];
        select.frame = CGRectMake(12, 39, panel.bounds.size.width - 112, 36);
        select.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        select.backgroundColor = UIColor.systemGreenColor;
        select.layer.cornerRadius = 9;
        [select setTitleColor:UIColor.blackColor forState:UIControlStateNormal];
        [select setTitle:@"Select element" forState:UIControlStateNormal];
        select.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        [select addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) { SGInspectSelectTapped(); }] forControlEvents:UIControlEventTouchUpInside];
        [panel addSubview:select];
        sg_inspectSelectButton = select;

        UIButton *copy = [UIButton buttonWithType:UIButtonTypeSystem];
        copy.frame = CGRectMake(panel.bounds.size.width - 92, 39, 80, 36);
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
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:tapTarget action:@selector(handleTap:)];
        tap.cancelsTouchesInView = NO;
        tap.delaysTouchesBegan = NO;
        tap.delaysTouchesEnded = NO;
        SGInspectGestureDelegate *delegate = [SGInspectGestureDelegate new];
        delegate.panel = panel;
        tap.delegate = delegate;
        [window addGestureRecognizer:tap];
        sg_inspectTap = tap;
        sg_inspectDelegate = delegate;
        sg_inspectRefreshTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *timer) {
            SGInspectRefresh();
        }];
        SGInspectRefresh();
    });
}
