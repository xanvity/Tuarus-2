// Taurus 2 custom queue. Spotify remains the source of playback state and supported actions.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Headers/SPTPlayer.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SleepTimer.h"
#import "Redesigned/Kit/SGRBridges.h"

extern id SGLandscapeRegisteredPlayer(void);
static char kSGRQueueGestureKey, kSGRQueueTargetKey;
static void SGROpenQueue(void);

static UIColor *SGRQAccent(void) { return [UIColor colorWithRed:0.20 green:0.82 blue:0.43 alpha:1]; }
static NSString *SGRQTitle(SPTPlayerTrack *t) {
    return [t.trackTitle isKindOfClass:NSString.class] && t.trackTitle.length ? t.trackTitle : @"Unknown track";
}
static NSString *SGRQArtist(SPTPlayerTrack *t) {
    return [t.artistName isKindOfClass:NSString.class] && t.artistName.length ? t.artistName : @"Unknown artist";
}

@interface SGRQueueSheet : UIViewController <SGPlayerStateObserver>
@property(nonatomic,strong) UIView *panel;
@property(nonatomic,strong) UIScrollView *scroll;
@property(nonatomic,strong) UIStackView *list;
@property(nonatomic,strong) UILabel *trackTitle;
@property(nonatomic,strong) UILabel *artist;
@property(nonatomic,strong) UIImageView *artwork;
@property(nonatomic,strong) UIButton *play;
@property(nonatomic,strong) UIButton *shuffle;
@property(nonatomic,strong) UIButton *repeat;
@property(nonatomic,strong) UIButton *timer;
@property(nonatomic,assign) BOOL closing;
@end

@implementation SGRQueueSheet
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.48];
    self.panel = [UIView new];
    self.panel.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithRed:0.055 green:0.060 blue:0.070 alpha:1]
            : [UIColor colorWithRed:0.985 green:0.985 blue:0.990 alpha:1];
    }];
    self.panel.layer.cornerRadius = 25;
    self.panel.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    self.panel.clipsToBounds = YES;
    [self.view addSubview:self.panel];

    UIView *handle = [[UIView alloc] initWithFrame:CGRectMake(0, 9, 36, 5)];
    handle.backgroundColor = UIColor.tertiaryLabelColor;
    handle.layer.cornerRadius = 2.5;
    handle.center = CGPointMake(self.view.bounds.size.width/2, 12);
    handle.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [self.panel addSubview:handle];

    UILabel *heading = [[UILabel alloc] initWithFrame:CGRectMake(22, 23, 180, 36)];
    heading.text = @"Queue";
    heading.font = [UIFont systemFontOfSize:25 weight:UIFontWeightBold];
    heading.textColor = UIColor.labelColor;
    [self.panel addSubview:heading];

    UIButton *done = [UIButton buttonWithType:UIButtonTypeSystem];
    done.frame = CGRectMake(self.view.bounds.size.width-76, 22, 56, 38);
    done.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [done setTitle:@"Done" forState:UIControlStateNormal];
    done.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    [done addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [self.panel addSubview:done];

    UILabel *playing = [[UILabel alloc] initWithFrame:CGRectMake(22, 63, 150, 18)];
    playing.text = @"NOW PLAYING";
    playing.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
    playing.textColor = SGRQAccent();
    [self.panel addSubview:playing];

    self.artwork = [[UIImageView alloc] initWithFrame:CGRectMake(22, 88, 54, 54)];
    self.artwork.backgroundColor = UIColor.tertiarySystemFillColor;
    self.artwork.layer.cornerRadius = 5;
    self.artwork.clipsToBounds = YES;
    self.artwork.contentMode = UIViewContentModeScaleAspectFill;
    [self.panel addSubview:self.artwork];

    self.trackTitle = [[UILabel alloc] initWithFrame:CGRectMake(89, 91, self.view.bounds.size.width-155, 23)];
    self.trackTitle.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    self.trackTitle.textColor = UIColor.labelColor;
    self.trackTitle.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.panel addSubview:self.trackTitle];

    self.artist = [[UILabel alloc] initWithFrame:CGRectMake(89, 116, self.view.bounds.size.width-155, 20)];
    self.artist.font = [UIFont systemFontOfSize:13];
    self.artist.textColor = UIColor.secondaryLabelColor;
    self.artist.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.panel addSubview:self.artist];

    self.play = [UIButton buttonWithType:UIButtonTypeSystem];
    self.play.frame = CGRectMake(self.view.bounds.size.width-58, 94, 36, 40);
    self.play.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    self.play.tintColor = UIColor.labelColor;
    [self.play addTarget:self action:@selector(togglePlayback) forControlEvents:UIControlEventTouchUpInside];
    [self.panel addSubview:self.play];

    UIView *rule = [[UIView alloc] initWithFrame:CGRectMake(22, 155, self.view.bounds.size.width-44, 0.5)];
    rule.backgroundColor = UIColor.separatorColor;
    rule.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.panel addSubview:rule];

    UILabel *upNext = [[UILabel alloc] initWithFrame:CGRectMake(22, 169, 180, 24)];
    upNext.text = @"Playing Next";
    upNext.font = [UIFont systemFontOfSize:19 weight:UIFontWeightBold];
    upNext.textColor = UIColor.labelColor;
    [self.panel addSubview:upNext];

    self.scroll = [UIScrollView new];
    self.scroll.alwaysBounceVertical = YES;
    [self.panel addSubview:self.scroll];
    self.list = [UIStackView new];
    self.list.axis = UILayoutConstraintAxisVertical;
    self.list.spacing = 0;
    [self.scroll addSubview:self.list];

    UIStackView *actions = [UIStackView new];
    actions.axis = UILayoutConstraintAxisHorizontal;
    actions.distribution = UIStackViewDistributionFillEqually;
    actions.spacing = 8;
    actions.frame = CGRectMake(16, self.view.bounds.size.height-88, self.view.bounds.size.width-32, 60);
    actions.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleWidth;
    self.shuffle = [self makeAction:@"Shuffle" icon:@"shuffle" selector:@selector(toggleShuffle)];
    self.repeat = [self makeAction:@"Repeat" icon:@"repeat" selector:@selector(toggleRepeat)];
    self.timer = [self makeAction:@"Timer" icon:@"timer" selector:@selector(showTimer)];
    [actions addArrangedSubview:self.shuffle];
    [actions addArrangedSubview:self.repeat];
    [actions addArrangedSubview:self.timer];
    [self.panel addSubview:actions];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)];
    [self.panel addGestureRecognizer:pan];
    [self rebuild];
    SGAddPlayerStateObserver(self);
}
- (UIButton *)makeAction:(NSString *)title icon:(NSString *)icon selector:(SEL)selector {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setImage:[UIImage systemImageNamed:icon] forState:UIControlStateNormal];
    [b setTitle:[@"  " stringByAppendingString:title] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    b.backgroundColor = UIColor.tertiarySystemBackgroundColor;
    b.layer.cornerRadius = 12;
    b.tintColor = UIColor.labelColor;
    [b addTarget:self action:selector forControlEvents:UIControlEventTouchUpInside];
    return b;
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
    CGFloat ph = MIN(h-20, MAX(420, h*0.72));
    self.panel.frame = CGRectMake(0, h-ph, w, ph);
    self.scroll.frame = CGRectMake(0, 202, w, ph-202-100);
    CGFloat contentHeight = [self.list systemLayoutSizeFittingSize:CGSizeMake(w, UILayoutFittingCompressedSize.height)].height;
    self.list.frame = CGRectMake(0, 0, w, contentHeight);
    self.scroll.contentSize = CGSizeMake(w, contentHeight);
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    self.view.alpha = 0;
    [UIView animateWithDuration:0.2 animations:^{ self.view.alpha = 1; }];
}
- (void)playerStateDidChange:(SPTPlayerState *)state {
    dispatch_async(dispatch_get_main_queue(), ^{ if (self.isViewLoaded && !self.closing) [self rebuild]; });
}
- (void)rebuild {
    SPTPlayerState *s = SGPlayerState();
    if (!s || !s.track) return;
    self.trackTitle.text = SGRQTitle(s.track);
    self.artist.text = SGRQArtist(s.track);
    [self.play setImage:[UIImage systemImageNamed:s.isPaused ? @"play.fill" : @"pause.fill"] forState:UIControlStateNormal];
    NSString *uri = SGURIString(s.track.URI), *artURI = nil;
    UIImage *art = SGRNowPlayingArtwork(&artURI, NULL);
    self.artwork.image = [artURI isEqualToString:uri] ? art : [UIImage systemImageNamed:@"music.note"];
    self.artwork.tintColor = UIColor.secondaryLabelColor;

    for (UIView *v in self.list.arrangedSubviews) [self.list removeArrangedSubview:v], [v removeFromSuperview];
    NSUInteger index = 0;
    for (id item in ([s.future isKindOfClass:NSArray.class] ? s.future : @[])) {
        if (![item isKindOfClass:NSClassFromString(@"SPTPlayerTrack")]) continue;
        SPTPlayerTrack *t = item;
        UIButton *row = [UIButton buttonWithType:UIButtonTypeCustom];
        row.tag = index++;
        row.frame = CGRectMake(0, 0, self.view.bounds.size.width, 66);
        UIImageView *cover = [[UIImageView alloc] initWithFrame:CGRectMake(22, 8, 49, 49)];
        cover.image = [UIImage systemImageNamed:@"music.note"];
        cover.tintColor = UIColor.secondaryLabelColor;
        __weak UIImageView *weakCover = cover;
        SGRLoadTrackArtwork(t, ^(UIImage *image) {
            if (image && weakCover) weakCover.image = image;
        });
        cover.backgroundColor = UIColor.tertiarySystemFillColor;
        cover.layer.cornerRadius = 4;
        cover.clipsToBounds = YES;
        [row addSubview:cover];
        UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(84, 8, self.view.bounds.size.width-128, 24)];
        name.text = SGRQTitle(t);
        name.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
        name.textColor = UIColor.labelColor;
        name.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [row addSubview:name];
        UILabel *by = [[UILabel alloc] initWithFrame:CGRectMake(84, 32, self.view.bounds.size.width-128, 20)];
        by.text = SGRQArtist(t);
        by.font = [UIFont systemFontOfSize:12];
        by.textColor = UIColor.secondaryLabelColor;
        by.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [row addSubview:by];
        UIImageView *grip = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"line.3.horizontal"]];
        grip.tintColor = UIColor.tertiaryLabelColor;
        grip.frame = CGRectMake(self.view.bounds.size.width-34, 22, 18, 20);
        grip.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        [row addSubview:grip];
        UIView *divider = [[UIView alloc] initWithFrame:CGRectMake(84, 65, self.view.bounds.size.width-106, 0.5)];
        divider.backgroundColor = UIColor.separatorColor;
        divider.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [row addSubview:divider];
        [row addTarget:self action:@selector(selectTrack:) forControlEvents:UIControlEventTouchUpInside];
        [self.list addArrangedSubview:row];
        [row.heightAnchor constraintEqualToConstant:66].active = YES;
    }
    if (!index) {
        UILabel *empty = [UILabel new];
        empty.text = @"No upcoming tracks";
        empty.textAlignment = NSTextAlignmentCenter;
        empty.textColor = UIColor.secondaryLabelColor;
        [self.list addArrangedSubview:empty];
        [empty.heightAnchor constraintEqualToConstant:72].active = YES;
    }
    [self.list layoutIfNeeded];
    CGFloat contentHeight = [self.list systemLayoutSizeFittingSize:CGSizeMake(self.view.bounds.size.width, UILayoutFittingCompressedSize.height)].height;
    self.list.frame = CGRectMake(0, 0, self.view.bounds.size.width, contentHeight);
    self.scroll.contentSize = CGSizeMake(self.view.bounds.size.width, contentHeight);
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
    self.shuffle.tintColor = s.options.shufflingContext ? SGRQAccent() : UIColor.labelColor;
    self.repeat.tintColor = (s.options.repeatingContext || s.options.repeatingTrack) ? SGRQAccent() : UIColor.labelColor;
    [self.repeat setImage:[UIImage systemImageNamed:s.options.repeatingTrack ? @"repeat.1" : @"repeat"] forState:UIControlStateNormal];
    self.timer.tintColor = (SGSleepTimerCurrentMode() != SGSleepTimerOff || s.sleepTimer) ? SGRQAccent() : UIColor.labelColor;
}
- (void)togglePlayback {
    id p = SGLandscapeRegisteredPlayer(); SPTPlayerState *s = SGPlayerState();
    if (s.isPaused && [p respondsToSelector:@selector(resume:)]) [p resume:nil];
    else if ([p respondsToSelector:@selector(pause:)]) [p pause:nil];
}
- (void)toggleShuffle {
    id p = SGLandscapeRegisteredPlayer(); SPTPlayerState *s = SGPlayerState();
    if ([p respondsToSelector:@selector(setShufflingContext:)]) [p setShufflingContext:!s.options.shufflingContext];
}
- (void)toggleRepeat {
    id p = SGLandscapeRegisteredPlayer(); SPTPlayerState *s = SGPlayerState();
    if (![p respondsToSelector:@selector(setRepeatingContext:)] || ![p respondsToSelector:@selector(setRepeatingTrack:)]) return;
    if (s.options.repeatingTrack) [p setRepeatingTrack:NO];
    else if (s.options.repeatingContext) { [p setRepeatingContext:NO]; [p setRepeatingTrack:YES]; }
    else [p setRepeatingContext:YES];
}
- (void)selectTrack:(UIButton *)sender {
    SPTPlayerState *s = SGPlayerState(); NSUInteger n = 0;
    for (id item in s.future) if ([item isKindOfClass:NSClassFromString(@"SPTPlayerTrack")]) {
        if (n++ == sender.tag) {
            id p = SGLandscapeRegisteredPlayer();
            if ([p respondsToSelector:@selector(skipToNextTrackWithOptions:track:)]) [p skipToNextTrackWithOptions:nil track:item];
            break;
        }
    }
}
- (void)showTimer {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Sleep Timer" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:@"15 minutes" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){ SGSetSleepTimer(SGSleepTimerAtTime,900); [self rebuild]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"30 minutes" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){ SGSetSleepTimer(SGSleepTimerAtTime,1800); [self rebuild]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"60 minutes" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){ SGSetSleepTimer(SGSleepTimerAtTime,3600); [self rebuild]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"End of track" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){ SGSetSleepTimer(SGSleepTimerEndOfTrack,0); [self rebuild]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Turn off timer" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *x){ SGSetSleepTimer(SGSleepTimerOff,0); [self rebuild]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = self.timer;
    a.popoverPresentationController.sourceRect = self.timer.bounds;
    [self presentViewController:a animated:YES completion:nil];
}
- (void)drag:(UIPanGestureRecognizer *)g {
    CGFloat y = [g translationInView:self.view].y;
    if (g.state == UIGestureRecognizerStateChanged && y > 0) self.panel.transform = CGAffineTransformMakeTranslation(0,y);
    if (g.state == UIGestureRecognizerStateEnded) {
        if (y > 100) [self close];
        else [UIView animateWithDuration:0.18 animations:^{ self.panel.transform = CGAffineTransformIdentity; }];
    }
}
- (void)close {
    if (self.closing) return; self.closing = YES;
    [UIView animateWithDuration:0.18 animations:^{ self.view.alpha = 0; } completion:^(__unused BOOL done){ [self dismissViewControllerAnimated:NO completion:nil]; }];
}
@end

@interface SGRQueueTapTarget : NSObject
- (void)open:(UITapGestureRecognizer *)gesture;
@end
@implementation SGRQueueTapTarget
- (void)open:(__unused UITapGestureRecognizer *)gesture { SGROpenQueue(); }
@end

static UIViewController *SGRQTop(UIViewController *c) {
    while (c.presentedViewController && !c.presentedViewController.isBeingDismissed) c = c.presentedViewController;
    if ([c isKindOfClass:UINavigationController.class]) return SGRQTop(((UINavigationController *)c).visibleViewController);
    if ([c isKindOfClass:UITabBarController.class]) return SGRQTop(((UITabBarController *)c).selectedViewController);
    return c;
}
static void SGROpenQueue(void) {
    UIWindow *w = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
            if (candidate.isKeyWindow) { w = candidate; break; }
        }
        if (w) break;
    }
    if (!w.rootViewController) return;
    UIViewController *top = SGRQTop(w.rootViewController);
    if (!top || top.presentedViewController) return;
    SGRQueueSheet *sheet = [SGRQueueSheet new];
    sheet.modalPresentationStyle = UIModalPresentationOverFullScreen;
    sheet.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    [top presentViewController:sheet animated:NO completion:nil];
}

void SGRInstallCustomQueue(UIView *button) {
    if (!button || objc_getAssociatedObject(button, &kSGRQueueGestureKey)) return;
    SGRQueueTapTarget *target = [SGRQueueTapTarget new];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:target action:@selector(open:)];
    tap.cancelsTouchesInView = YES;
    objc_setAssociatedObject(button, &kSGRQueueTargetKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(button, &kSGRQueueGestureKey, tap, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [button addGestureRecognizer:tap];
}
