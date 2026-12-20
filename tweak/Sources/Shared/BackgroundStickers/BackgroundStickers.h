#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#define SGKeyBackgroundStickersEnabled @"spotifyglass.stickers.enabled"
#define SGKeyBackgroundStickerPreset @"spotifyglass.stickers.preset"
#define SGKeyBackgroundStickerCustomPath @"spotifyglass.stickers.customPath"
#define SGKeyBackgroundStickerDensity @"spotifyglass.stickers.density"
#define SGKeyBackgroundStickerScale @"spotifyglass.stickers.scale"
#define SGKeyBackgroundStickerOpacity @"spotifyglass.stickers.opacity"

extern NSNotificationName _Nullable const SGBackgroundStickersDidChangeNotification;

typedef NS_ENUM(NSInteger, SGBackgroundStickerSurface) {
    SGBackgroundStickerSurfaceHome = 0,
    SGBackgroundStickerSurfaceSearch = 1,
    SGBackgroundStickerSurfaceLibrary = 2,
    SGBackgroundStickerSurfaceSettings = 3,
};

NS_ASSUME_NONNULL_BEGIN

BOOL SGBackgroundStickersEnabled(void);
NSString *SGBackgroundStickerPreset(void);
void SGSetBackgroundStickerPreset(NSString *preset);
NSString *SGBackgroundStickersSummary(void);
NSString *SGBackgroundStickersCustomDirectory(void);
NSArray<NSString *> *SGBackgroundStickerCustomFiles(void);
NSString *SGBackgroundStickerImportImage(UIImage *image);
UIImage * _Nullable SGBackgroundStickerImageForCurrentConfig(void);
CGFloat SGBackgroundStickerDensity(void);
CGFloat SGBackgroundStickerScale(void);
CGFloat SGBackgroundStickerOpacity(void);
void SGBackgroundStickersAttachToView(UIView *hostView, SGBackgroundStickerSurface surface);
UIViewController *SGBackgroundStickersSettingsPage(void);

NS_ASSUME_NONNULL_END
