#import "BackgroundStickers.h"
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>

NSNotificationName const SGBackgroundStickersDidChangeNotification = @"spotifyglass.stickers.didChange";

static NSString *const kStickerOverlayTag = @"SGBackgroundStickerOverlayView";
static char kStickerLayerKey;

@interface SGStickerOverlayView : UIView
@property (nonatomic, assign) SGBackgroundStickerSurface surface;
- (void)rebuildStickers;
@end

@interface SGStickerPickerHost : NSObject <UIDocumentPickerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@property (nonatomic, weak) UIViewController *presenter;
@property (nonatomic, copy) void (^onImported)(NSString *path);
@end

static SGStickerPickerHost *sg_activeStickerPicker;

@implementation SGStickerPickerHost

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    sg_activeStickerPicker = nil;
    if (!url) return;
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSData *data = [NSData dataWithContentsOfURL:url];
    if (scoped) [url stopAccessingSecurityScopedResource];
    UIImage *img = data.length ? [UIImage imageWithData:data] : nil;
    if (!img) return;
    NSString *saved = SGBackgroundStickerImportImage(img);
    if (saved && self.onImported) self.onImported(saved);
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    sg_activeStickerPicker = nil;
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey,id> *)info {
    UIImage *img = info[UIImagePickerControllerEditedImage] ?: info[UIImagePickerControllerOriginalImage];
    [picker dismissViewControllerAnimated:YES completion:nil];
    sg_activeStickerPicker = nil;
    if (!img) return;
    NSString *saved = SGBackgroundStickerImportImage(img);
    if (saved && self.onImported) self.onImported(saved);
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
    sg_activeStickerPicker = nil;
}

@end

static UIImage *sg_renderPresetSticker(NSString *preset) {
    CGSize size = CGSizeMake(96, 96);
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = NO;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef c = ctx.CGContext;
        if ([preset isEqualToString:@"bats"]) {
            [[UIColor colorWithWhite:1.0 alpha:0.92] setFill];
            CGContextTranslateCTM(c, 48, 52);
            UIBezierPath *body = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(-9, -12, 18, 24)];
            [body fill];
            UIBezierPath *leftWing = [UIBezierPath bezierPath];
            [leftWing moveToPoint:CGPointMake(-8, -4)];
            [leftWing addQuadCurveToPoint:CGPointMake(-40, -14) controlPoint:CGPointMake(-24, -22)];
            [leftWing addQuadCurveToPoint:CGPointMake(-30, 4) controlPoint:CGPointMake(-38, -2)];
            [leftWing addQuadCurveToPoint:CGPointMake(-20, 10) controlPoint:CGPointMake(-26, 10)];
            [leftWing addLineToPoint:CGPointMake(-8, 4)];
            [leftWing closePath];
            [leftWing fill];
            UIBezierPath *rightWing = [UIBezierPath bezierPath];
            [rightWing moveToPoint:CGPointMake(8, -4)];
            [rightWing addQuadCurveToPoint:CGPointMake(40, -14) controlPoint:CGPointMake(24, -22)];
            [rightWing addQuadCurveToPoint:CGPointMake(30, 4) controlPoint:CGPointMake(38, -2)];
            [rightWing addQuadCurveToPoint:CGPointMake(20, 10) controlPoint:CGPointMake(26, 10)];
            [rightWing addLineToPoint:CGPointMake(8, 4)];
            [rightWing closePath];
            [rightWing fill];
        } else if ([preset isEqualToString:@"snow"]) {
            [[UIColor colorWithWhite:1.0 alpha:0.95] setStroke];
            CGContextSetLineCap(c, kCGLineCapRound);
            CGContextSetLineWidth(c, 4.0);
            CGPoint center = CGPointMake(48, 48);
            for (int i = 0; i < 6; i++) {
                CGFloat angle = i * (M_PI / 3.0);
                CGFloat dx = cos(angle) * 32.0;
                CGFloat dy = sin(angle) * 32.0;
                CGContextMoveToPoint(c, center.x, center.y);
                CGContextAddLineToPoint(c, center.x + dx, center.y + dy);
                CGContextStrokePath(c);
            }
            [[UIColor colorWithWhite:1.0 alpha:0.95] setFill];
            CGContextFillEllipseInRect(c, CGRectMake(42, 42, 12, 12));
        } else {
            // hello_kitty / default kawaii bow & cat silhouette
            [[UIColor colorWithWhite:1.0 alpha:0.92] setFill];
            CGContextFillEllipseInRect(c, CGRectMake(16, 26, 64, 50));
            // Ears
            UIBezierPath *lEar = [UIBezierPath bezierPath];
            [lEar moveToPoint:CGPointMake(22, 36)];
            [lEar addLineToPoint:CGPointMake(20, 14)];
            [lEar addLineToPoint:CGPointMake(40, 28)];
            [lEar closePath];
            [lEar fill];
            UIBezierPath *rEar = [UIBezierPath bezierPath];
            [rEar moveToPoint:CGPointMake(74, 36)];
            [rEar addLineToPoint:CGPointMake(76, 14)];
            [rEar addLineToPoint:CGPointMake(56, 28)];
            [rEar closePath];
            [rEar fill];
            // Signature bow on right ear
            [[UIColor systemPinkColor] setFill];
            CGContextFillEllipseInRect(c, CGRectMake(58, 16, 16, 14));
            CGContextFillEllipseInRect(c, CGRectMake(74, 16, 16, 14));
            CGContextFillEllipseInRect(c, CGRectMake(68, 19, 12, 10));
            // Eyes & nose
            [[UIColor colorWithWhite:0.12 alpha:1.0] setFill];
            CGContextFillEllipseInRect(c, CGRectMake(31, 48, 8, 10));
            CGContextFillEllipseInRect(c, CGRectMake(57, 48, 8, 10));
            [[UIColor systemYellowColor] setFill];
            CGContextFillEllipseInRect(c, CGRectMake(44, 58, 8, 6));
        }
    }];
}

BOOL SGBackgroundStickersEnabled(void) {
    return SGFlag(SGKeyBackgroundStickersEnabled, NO);
}

NSString *SGBackgroundStickerPreset(void) {
    NSString *p = [[NSUserDefaults standardUserDefaults] stringForKey:SGKeyBackgroundStickerPreset];
    return p.length ? p : @"hello_kitty";
}

void SGSetBackgroundStickerPreset(NSString *preset) {
    NSString *clean = preset.length ? preset : @"hello_kitty";
    [[NSUserDefaults standardUserDefaults] setObject:clean forKey:SGKeyBackgroundStickerPreset];
    [[NSNotificationCenter defaultCenter] postNotificationName:SGBackgroundStickersDidChangeNotification object:clean];
}

CGFloat SGBackgroundStickerDensity(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:SGKeyBackgroundStickerDensity];
    CGFloat d = v ? [v doubleValue] : 1.0;
    return MAX(0.4, MIN(2.5, d));
}

CGFloat SGBackgroundStickerScale(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:SGKeyBackgroundStickerScale];
    CGFloat s = v ? [v doubleValue] : 1.0;
    return MAX(0.5, MIN(2.0, s));
}

CGFloat SGBackgroundStickerOpacity(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:SGKeyBackgroundStickerOpacity];
    CGFloat o = v ? [v doubleValue] : 0.22;
    return MAX(0.05, MIN(0.75, o));
}

NSString *SGBackgroundStickersCustomDirectory(void) {
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *base = paths.firstObject ?: NSTemporaryDirectory();
    NSString *dir = [base stringByAppendingPathComponent:@"BackgroundStickers"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

NSArray<NSString *> *SGBackgroundStickerCustomFiles(void) {
    NSString *dir = SGBackgroundStickersCustomDirectory();
    NSArray<NSString *> *entries = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil] ?: @[];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *name in [entries sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)]) {
        NSString *ext = name.pathExtension.lowercaseString;
        if ([ext isEqualToString:@"png"] || [ext isEqualToString:@"jpg"] || [ext isEqualToString:@"jpeg"] || [ext isEqualToString:@"webp"]) {
            [out addObject:[dir stringByAppendingPathComponent:name]];
        }
    }
    return out;
}

NSString *SGBackgroundStickerImportImage(UIImage *image) {
    if (!image) return nil;
    NSData *png = UIImagePNGRepresentation(image);
    if (!png.length) return nil;
    NSString *name = [NSString stringWithFormat:@"sticker_%lld.png", (long long)([[NSDate date] timeIntervalSince1970] * 1000)];
    NSString *path = [SGBackgroundStickersCustomDirectory() stringByAppendingPathComponent:name];
    if (![png writeToFile:path atomically:YES]) return nil;
    [[NSUserDefaults standardUserDefaults] setObject:path forKey:SGKeyBackgroundStickerCustomPath];
    SGSetBackgroundStickerPreset(@"custom");
    return path;
}

UIImage *SGBackgroundStickerImageForCurrentConfig(void) {
    NSString *preset = SGBackgroundStickerPreset();
    if ([preset isEqualToString:@"custom"]) {
        NSString *customPath = [[NSUserDefaults standardUserDefaults] stringForKey:SGKeyBackgroundStickerCustomPath];
        if (customPath.length && [[NSFileManager defaultManager] fileExistsAtPath:customPath]) {
            UIImage *img = [UIImage imageWithContentsOfFile:customPath];
            if (img) return img;
        }
        NSArray<NSString *> *files = SGBackgroundStickerCustomFiles();
        if (files.count) {
            UIImage *img = [UIImage imageWithContentsOfFile:files.firstObject];
            if (img) return img;
        }
    }
    return sg_renderPresetSticker(preset);
}

NSString *SGBackgroundStickersSummary(void) {
    if (!SGBackgroundStickersEnabled()) return @"Off";
    NSString *p = SGBackgroundStickerPreset();
    if ([p isEqualToString:@"bats"]) return @"Bats";
    if ([p isEqualToString:@"snow"]) return @"Snow";
    if ([p isEqualToString:@"custom"]) return @"Custom";
    return @"Hello Kitty";
}

@implementation SGStickerOverlayView

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.backgroundColor = UIColor.clearColor;
    self.clipsToBounds = YES;
    self.accessibilityIdentifier = kStickerOverlayTag;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(rebuildStickers)
                                                 name:SGBackgroundStickersDidChangeNotification
                                               object:nil];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self rebuildStickers];
}

- (void)rebuildStickers {
    for (UIView *sub in [self.subviews copy]) [sub removeFromSuperview];
    if (!SGBackgroundStickersEnabled()) {
        self.hidden = YES;
        return;
    }
    UIImage *img = SGBackgroundStickerImageForCurrentConfig();
    if (!img || CGRectIsEmpty(self.bounds)) {
        self.hidden = YES;
        return;
    }
    self.hidden = NO;
    CGFloat alpha = SGBackgroundStickerOpacity();
    CGFloat scale = SGBackgroundStickerScale();
    CGFloat density = SGBackgroundStickerDensity();
    CGFloat cellW = MAX(88.0, 148.0 / sqrt(density));
    CGFloat cellH = MAX(88.0, 148.0 / sqrt(density));
    CGFloat tileW = 54.0 * scale;
    CGFloat tileH = 54.0 * scale;

    NSInteger cols = (NSInteger)ceil(self.bounds.size.width / cellW) + 1;
    NSInteger rows = (NSInteger)ceil(self.bounds.size.height / cellH) + 1;
    NSInteger idx = 0;
    for (NSInteger r = 0; r < rows; r++) {
        CGFloat offsetX = (r % 2 == 0) ? 0.0 : cellW * 0.5;
        for (NSInteger c = 0; c < cols; c++) {
            idx++;
            CGFloat x = c * cellW + offsetX - 18.0;
            CGFloat y = r * cellH + ((idx % 3) * 10.0) - 18.0;
            UIImageView *iv = [[UIImageView alloc] initWithImage:img];
            iv.frame = CGRectMake(x, y, tileW, tileH);
            iv.alpha = alpha;
            iv.contentMode = UIViewContentModeScaleAspectFit;
            CGFloat deg = ((idx % 5) - 2) * 7.0;
            iv.transform = CGAffineTransformMakeRotation(deg * M_PI / 180.0);
            [self addSubview:iv];
        }
    }
}

@end

void SGBackgroundStickersAttachToView(UIView *hostView, SGBackgroundStickerSurface surface) {
    if (!hostView) return;
    SGStickerOverlayView *overlay = objc_getAssociatedObject(hostView, &kStickerLayerKey);
    if (!overlay) {
        overlay = [[SGStickerOverlayView alloc] initWithFrame:hostView.bounds];
        overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        objc_setAssociatedObject(hostView, &kStickerLayerKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    overlay.surface = surface;
    if (overlay.superview != hostView) {
        [hostView insertSubview:overlay atIndex:0];
    }
    overlay.frame = hostView.bounds;
    [overlay rebuildStickers];
}

static void sg_presentStickerImporter(UIViewController *vc, void (^done)(NSString *path)) {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Import Custom Sticker"
                                                                  message:@"Choose a PNG, JPG, or photo from your library."
                                                           preferredStyle:UIAlertControllerStyleActionSheet];
    SGStickerPickerHost *host = [SGStickerPickerHost new];
    host.presenter = vc;
    host.onImported = done;
    sg_activeStickerPicker = host;

    [sheet addAction:[UIAlertAction actionWithTitle:@"Photo Library" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        UIImagePickerController *picker = [UIImagePickerController new];
        picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
        picker.delegate = host;
        [vc presentViewController:picker animated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Files (PNG / Image)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSArray<UTType *> *types = @[UTTypePNG, UTTypeJPEG, UTTypeImage];
        UIDocumentPickerViewController *doc = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types];
        doc.delegate = host;
        [vc presentViewController:doc animated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        sg_activeStickerPicker = nil;
    }]];
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = vc.view;
        sheet.popoverPresentationController.sourceRect = vc.view.bounds;
    }
    [vc presentViewController:sheet animated:YES completion:nil];
}

@interface SGStickerPresetController : UITableViewController
@end

@implementation SGStickerPresetController {
    NSArray<NSArray<NSString *> *> *_presets;
}

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        self.title = @"Sticker Pack";
        _presets = @[
            @[@"hello_kitty", @"Hello Kitty"],
            @[@"bats", @"Bats"],
            @[@"snow", @"Snow"],
            @[@"custom", @"Custom Sticker"],
        ];
    }
    return self;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)_presets.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"cell"];
    NSArray<NSString *> *item = _presets[indexPath.row];
    cell.textLabel.text = item[1];
    cell.imageView.image = sg_renderPresetSticker(item[0]);
    cell.accessoryType = [SGBackgroundStickerPreset() isEqualToString:item[0]] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *key = _presets[indexPath.row][0];
    if ([key isEqualToString:@"custom"]) {
        NSArray<NSString *> *files = SGBackgroundStickerCustomFiles();
        if (files.count) {
            [[NSUserDefaults standardUserDefaults] setObject:files.firstObject forKey:SGKeyBackgroundStickerCustomPath];
            SGSetBackgroundStickerPreset(@"custom");
            [tableView reloadData];
            return;
        }
        __weak typeof(self) weakSelf = self;
        sg_presentStickerImporter(self, ^(NSString *path) {
            [weakSelf.tableView reloadData];
        });
        return;
    }
    SGSetBackgroundStickerPreset(key);
    [tableView reloadData];
}

@end

UIViewController *SGBackgroundStickersSettingsPage(void) {
    SGModRow *enabled = SGOptionRow(@"Background Stickers", @"Show stickers across Home, Search, Library, and Taurus Settings", SGKeyBackgroundStickersEnabled);
    enabled.changed = ^(BOOL on) {
        [[NSNotificationCenter defaultCenter] postNotificationName:SGBackgroundStickersDidChangeNotification object:@(on)];
    };

    SGModRow *pack = SGPageRow(@"Sticker Pack", ^UIViewController *{
        return [[SGStickerPresetController alloc] init];
    });
    pack.value = ^NSString *{ return SGBackgroundStickersSummary(); };
    pack.refreshOn = SGBackgroundStickersDidChangeNotification;

    SGModRow *importRow = SGActionRow(@"Import Custom Sticker", @"Pick a PNG or photo from Library or Files", ^{
        UIViewController *vc = nil;
        if (@available(iOS 13.0, *)) {
            for (UIWindowScene *scene in UIApplication.sharedApplication.connectedScenes) {
                if (scene.activationState == UISceneActivationStateForegroundActive) {
                    for (UIWindow *window in scene.windows) {
                        if (window.isKeyWindow && window.rootViewController) {
                            vc = window.rootViewController;
                            break;
                        }
                    }
                    if (!vc) {
                        for (UIWindow *window in scene.windows) {
                            if (window.rootViewController) {
                                vc = window.rootViewController;
                                break;
                            }
                        }
                    }
                }
            }
        }
        while (vc.presentedViewController) vc = vc.presentedViewController;
        sg_presentStickerImporter(vc, ^(NSString *path) {
            [[NSNotificationCenter defaultCenter] postNotificationName:SGBackgroundStickersDidChangeNotification object:path];
        });
    });

    SGModRow *surfaces = SGStatRow(@"Enabled Surfaces", ^NSString *{
        return @"Home · Search · Library · Taurus Settings";
    });

    return [[SGModPage alloc] initWithTitle:@"Background Stickers"
                                    intro:@"Layer subtle repeating stickers behind Home, Search, Library, and Taurus Settings."
                                 sections:@[
        SGSection(@"Stickers", @[enabled, pack, importRow, surfaces]),
    ]
                                   footer:nil];
}
