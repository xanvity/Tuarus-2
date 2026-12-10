#import <AVFoundation/AVFoundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>
#import "CustomBackgrounds.h"
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"

NSString *const SGCustomBackgroundDidChangeNotification = @"com.taurus.customBackground.didChange";
NSString *const SGCustomBackgroundThemeKey = @"taurus.customBackground.theme";
NSString *const SGCustomBackgroundVideoKey = @"taurus.customBackground.video";
NSString *const SGCustomBackgroundMatchColorsKey = @"taurus.customBackground.matchColors";
NSString *const SGCustomBackgroundDimKey = @"taurus.customBackground.dim";
static char kSurfaceKey, kPickerKey;

static NSArray<NSString *> *SGCBThemes(void) {
    return @[@"Original", @"Laser Show", @"Christmas", @"Sunset", @"Cyberpunk"];
}
static NSInteger SGCBTheme(void) {
    NSInteger value = SGInt(SGCustomBackgroundThemeKey, 0);
    return MAX(0, MIN((NSInteger)SGCBThemes().count - 1, value));
}
static UIColor *SGCBColor(uint32_t rgb) {
    return [UIColor colorWithRed:((rgb >> 16) & 255) / 255.0 green:((rgb >> 8) & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:1];
}
UIColor *SGCustomBackgroundAccent(void) {
    if (!SGFlag(SGCustomBackgroundMatchColorsKey, YES)) return nil;
    if (SGCBTheme() == 0 && !SGCustomBackgroundIsEnabled()) return nil;
    static const uint32_t colors[] = {0x1ED760, 0x9B7BFF, 0xE7B85C, 0xFF9A62, 0x38D8F2};
    return SGCBColor(colors[SGCBTheme()]);
}
BOOL SGCustomBackgroundIsEnabled(void) {
    NSString *path = [NSUserDefaults.standardUserDefaults stringForKey:SGCustomBackgroundVideoKey];
    return path.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:path];
}

static AVQueuePlayer *sgSharedPlayer;
static AVPlayerLooper *sgSharedLooper;
static NSString *sgSharedPath;

static AVQueuePlayer *SGCBSharedPlayer(void) {
    NSString *path = [NSUserDefaults.standardUserDefaults stringForKey:SGCustomBackgroundVideoKey];
    if (path != sgSharedPath && ![path isEqualToString:sgSharedPath]) {
        [sgSharedPlayer pause];
        [sgSharedLooper disableLooping];
        sgSharedLooper = nil;
        sgSharedPlayer = nil;
        sgSharedPath = [path copy];
        if (path.length && [[NSFileManager defaultManager] fileExistsAtPath:path]) {
            AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:path]
                options:@{AVURLAssetPreferPreciseDurationAndTimingKey:@NO}];
            AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:asset];
            sgSharedPlayer = [AVQueuePlayer queuePlayerWithItems:@[item]];
            sgSharedPlayer.muted = YES;
            sgSharedPlayer.allowsExternalPlayback = NO;
            sgSharedPlayer.preventsDisplaySleepDuringVideoPlayback = NO;
            sgSharedLooper = [AVPlayerLooper playerLooperWithPlayer:sgSharedPlayer templateItem:item];
        }
    }
    return sgSharedPlayer;
}

static void SGCBUpdateSharedPlayback(void) {
    AVQueuePlayer *player = SGCBSharedPlayer();
    BOOL shouldPlay = UIApplication.sharedApplication.applicationState == UIApplicationStateActive &&
        !NSProcessInfo.processInfo.lowPowerModeEnabled && !UIAccessibilityIsReduceMotionEnabled() &&
        SGCustomBackgroundIsEnabled();
    if (shouldPlay && player && player.rate == 0) [player play];
    else if (!shouldPlay && player && player.rate != 0) [player pause];
}

@interface SGCustomBackgroundSurface : UIView
@property(nonatomic,strong) AVPlayerLayer *playerLayer;
@property(nonatomic,strong) CALayer *dimLayer;
- (void)refresh;
- (void)updatePlayback;
@end
@implementation SGCustomBackgroundSurface
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    self.opaque = NO;
    self.backgroundColor = UIColor.clearColor;
    self.clipsToBounds = YES;
    _playerLayer = [AVPlayerLayer layer];
    _playerLayer.videoGravity = AVLayerVideoGravityResizeAspectFill;
    [self.layer addSublayer:_playerLayer];
    _dimLayer = [CALayer layer];
    _dimLayer.backgroundColor = UIColor.blackColor.CGColor;
    [self.layer addSublayer:_dimLayer];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(updatePlayback) name:UIApplicationDidBecomeActiveNotification object:nil];
    [center addObserver:self selector:@selector(updatePlayback) name:UIApplicationWillResignActiveNotification object:nil];
    [center addObserver:self selector:@selector(updatePlayback) name:NSProcessInfoPowerStateDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(refresh) name:SGCustomBackgroundDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(refresh) name:UIAccessibilityReduceMotionStatusDidChangeNotification object:nil];
    [self refresh];
    return self;
}
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
- (void)layoutSubviews { [super layoutSubviews]; _playerLayer.frame = self.bounds; _dimLayer.frame = self.bounds; }
- (void)refresh {
    _playerLayer.player = SGCBSharedPlayer();
    BOOL enabled = SGCustomBackgroundIsEnabled();
    self.hidden = !enabled;
    CGFloat dim = [NSUserDefaults.standardUserDefaults objectForKey:SGCustomBackgroundDimKey] ? [NSUserDefaults.standardUserDefaults floatForKey:SGCustomBackgroundDimKey] : 0.34;
    _dimLayer.opacity = enabled ? (float)MAX(0, MIN(0.8, dim)) : 0;
    if (self.superview) self.superview.backgroundColor = enabled ? UIColor.clearColor : SGPageBackground();
    [self updatePlayback];
}
- (void)updatePlayback {
    SGCBUpdateSharedPlayback();
}
- (void)didMoveToWindow { [super didMoveToWindow]; [self updatePlayback]; }
@end

void SGCustomBackgroundApplyToView(UIView *view) {
    if (!view || !NSThread.isMainThread) return;
    SGCustomBackgroundSurface *surface = objc_getAssociatedObject(view, &kSurfaceKey);
    if (!surface) {
        surface = [[SGCustomBackgroundSurface alloc] initWithFrame:view.bounds];
        surface.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        objc_setAssociatedObject(view, &kSurfaceKey, surface, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if ([view isKindOfClass:UITableView.class]) {
        UITableView *table = (UITableView *)view;
        if (table.backgroundView != surface) table.backgroundView = surface;
        surface.frame = table.bounds;
    } else {
        if (surface.superview != view) [view insertSubview:surface atIndex:0];
        surface.frame = view.bounds;
        [view sendSubviewToBack:surface];
    }
    surface.hidden = !SGCustomBackgroundIsEnabled();
    view.backgroundColor = SGCustomBackgroundIsEnabled() ? UIColor.clearColor : SGPageBackground();
}

@interface SGCustomBackgroundPicker : NSObject <UIDocumentPickerDelegate>
@end
@implementation SGCustomBackgroundPicker
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *source = urls.firstObject;
    if (!source) return;
    BOOL scoped = [source startAccessingSecurityScopedResource];
    NSError *error = nil;
    NSURL *directory = [[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"TaurusBackgrounds" isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:&error];
    if (!error) {
        NSString *extension = source.pathExtension.length ? source.pathExtension : @"mov";
        NSURL *destination = [directory URLByAppendingPathComponent:[NSString stringWithFormat:@"background-%@.%@", NSUUID.UUID.UUIDString, extension]];
        if ([[NSFileManager defaultManager] copyItemAtURL:source toURL:destination error:&error]) {
            NSString *old = [NSUserDefaults.standardUserDefaults stringForKey:SGCustomBackgroundVideoKey];
            if (old.length) [[NSFileManager defaultManager] removeItemAtPath:old error:nil];
            [NSUserDefaults.standardUserDefaults setObject:destination.path forKey:SGCustomBackgroundVideoKey];
            [NSUserDefaults.standardUserDefaults setBool:YES forKey:SGCustomBackgroundMatchColorsKey];
            [NSNotificationCenter.defaultCenter postNotificationName:SGCustomBackgroundDidChangeNotification object:nil];
            SGLog(@"custom backgrounds: imported video %@", destination.lastPathComponent);
        }
    }
    if (error) SGLog(@"custom backgrounds: import failed: %@", error);
    if (scoped) [source stopAccessingSecurityScopedResource];
}
@end
static void SGCBImport(void) {
    UIViewController *presenter = SGTopController();
    if ([presenter isKindOfClass:UINavigationController.class]) {
        presenter = ((UINavigationController *)presenter).topViewController ?: presenter;
    } else if (presenter.navigationController) {
        presenter = presenter.navigationController.topViewController ?: presenter;
    }
    if (!presenter) return;
    SGCustomBackgroundPicker *delegate = [SGCustomBackgroundPicker new];
    objc_setAssociatedObject(presenter, &kPickerKey, delegate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UTType *movieType = [UTType typeWithIdentifier:@"public.movie"];
    UTType *videoType = [UTType typeWithIdentifier:@"public.video"];
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[movieType, videoType] asCopy:NO];
    picker.delegate = delegate; picker.allowsMultipleSelection = NO;
    [presenter presentViewController:picker animated:YES completion:nil];
}
static void SGCBOpenGallerySource(UIViewController *presenter, NSString *title, NSString *url) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
        message:@"Open the creator's original page, download a video to Files, then return here and tap Import background video. Choose a 4K MP4 where available and check the Pixabay Content License before using it. Do not redistribute the original file separately." 
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Open source" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSURL *target = [NSURL URLWithString:url];
        if (target) [UIApplication.sharedApplication openURL:target options:@{} completionHandler:nil];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [presenter presentViewController:alert animated:YES completion:nil];
}
static void SGCBShowGallery(void) {
    UIViewController *presenter = SGTopController();
    if ([presenter isKindOfClass:UINavigationController.class]) presenter = ((UINavigationController *)presenter).topViewController ?: presenter;
    if (!presenter) return;
    UIAlertController *gallery = [UIAlertController alertControllerWithTitle:@"4K Background Gallery"
        message:@"Curated moving backgrounds. Download from the original creator, then import the video into Taurus." 
        preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSArray<NSString *> *> *items = @[
        @[@"Laser & Energy Waves", @"https://pixabay.com/videos/search/laser%20lights/"],
        @[@"Christmas & Winter", @"https://pixabay.com/videos/search/christmas%204k/"],
        @[@"Fireworks", @"https://pixabay.com/videos/search/fireworks%204k/"],
        @[@"Cyberpunk Geometry", @"https://pixabay.com/videos/search/cyberpunk/"],
        @[@"Golden Light / Sunset Style", @"https://pixabay.com/videos/search/sunset%204k/"],
        @[@"Original CC0 4K Abstract Pack", @"https://lampe332.itch.io/flowing-light-backgrounds"],
        @[@"Browse More 4K Backgrounds", @"https://pixabay.com/videos/"]
    ];
    for (NSArray<NSString *> *item in items) {
        [gallery addAction:[UIAlertAction actionWithTitle:item[0] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            SGCBOpenGallerySource(presenter, item[0], item[1]);
        }]];
    }
    [gallery addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *popover = gallery.popoverPresentationController;
    if (popover) { popover.sourceView = presenter.view; popover.sourceRect = CGRectMake(CGRectGetMidX(presenter.view.bounds), CGRectGetMidY(presenter.view.bounds), 1, 1); }
    [presenter presentViewController:gallery animated:YES completion:nil];
}

UIViewController *SGCustomBackgroundSettingsPage(void) {
    SGModRow *theme = SGMenuRow(@"Color theme", SGCBThemes(), ^NSString *{ return SGCBThemes()[SGCBTheme()]; }, ^(NSInteger index) {
        SGSetInt(SGCustomBackgroundThemeKey, MAX(0, MIN((NSInteger)SGCBThemes().count - 1, index)));
        [NSNotificationCenter.defaultCenter postNotificationName:SGCustomBackgroundDidChangeNotification object:nil];
    });
    theme.info = @"Choose the accent palette used by Taurus cards, controls and text when Match interface colors is enabled.";
    theme.refreshOn = SGCustomBackgroundDidChangeNotification;
    SGModRow *match = SGOptionRow(@"Match interface colors", @"Coordinate Taurus accents and surfaces with the selected background", SGCustomBackgroundMatchColorsKey);
    match.defaultOn = YES;
    SGModRow *import = SGActionRow(@"Import background video", @"Choose a video from Files. Muted playback loops while Spotify is open.", ^{ SGCBImport(); });
    SGModRow *gallery = SGActionRow(@"Browse 4K Background Gallery", @"Explore curated laser, Christmas, fireworks, sunset-style and abstract video collections.", ^{ SGCBShowGallery(); });
    gallery.symbol = @"sparkles.rectangle.stack";
    import.symbol = @"video.badge.plus";
    SGModRow *current = SGStatActionRow(@"Current video", @"Imported video used as the moving background", ^NSString *{
        NSString *path = [NSUserDefaults.standardUserDefaults stringForKey:SGCustomBackgroundVideoKey];
        return path.length && [[NSFileManager defaultManager] fileExistsAtPath:path] ? [path lastPathComponent] : @"None";
    }, ^{
        NSString *path = [NSUserDefaults.standardUserDefaults stringForKey:SGCustomBackgroundVideoKey];
        if (path.length) {
            [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
            [NSUserDefaults.standardUserDefaults removeObjectForKey:SGCustomBackgroundVideoKey];
            [NSNotificationCenter.defaultCenter postNotificationName:SGCustomBackgroundDidChangeNotification object:nil];
        }
    });
    current.info = @"Tap this row to remove the currently imported video.";
    current.refreshOn = SGCustomBackgroundDidChangeNotification;
    SGModRow *dim = SGSliderRow(@"Background dim", @"Darken bright footage to keep interface text readable", 0.10, 0.75, 0.05, ^double {
        return [NSUserDefaults.standardUserDefaults objectForKey:SGCustomBackgroundDimKey] ? [NSUserDefaults.standardUserDefaults doubleForKey:SGCustomBackgroundDimKey] : 0.34;
    }, ^(double value) {
        [NSUserDefaults.standardUserDefaults setDouble:value forKey:SGCustomBackgroundDimKey];
        [NSNotificationCenter.defaultCenter postNotificationName:SGCustomBackgroundDidChangeNotification object:nil];
    }, ^NSString *(double value) { return [NSString stringWithFormat:@"%.0f%%", value * 100]; });
    SGModRow *quality = SGStatRow(@"Video playback", ^NSString *{ return @"4K source supported"; });
    quality.info = @"4K source videos can be imported. Actual playback resolution and frame rate depend on the source codec and device capabilities.";
    SGModSection *section = SGNotedSection(nil, @[theme, match, gallery, import, current, dim, quality],
        @"Videos are muted and looped. Playback pauses in the background, Low Power Mode and Reduce Motion. Gallery links open original creator listings; downloaded videos are imported from Files and remain on-device.");
    return [[SGModPage alloc] initWithTitle:@"Custom Backgrounds" intro:@"Give Spotify a moving visual theme." sections:@[section] footer:nil];
}
