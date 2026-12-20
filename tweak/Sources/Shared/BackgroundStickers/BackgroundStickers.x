#import <UIKit/UIKit.h>
#import "Core/SGCore.h"
#import "Shared/BackgroundStickers/BackgroundStickers.h"

static void sg_attachStickerToControllerIfMatched(UIViewController *vc) {
    if (!vc || !vc.isViewLoaded) return;
    NSString *cls = NSStringFromClass(vc.class);
    SGBackgroundStickerSurface surface = SGBackgroundStickerSurfaceHome;
    BOOL matched = NO;
    if ([cls containsString:@"ModSettings"] || [cls containsString:@"SGModPage"] || [cls containsString:@"SGPage"]) {
        surface = SGBackgroundStickerSurfaceSettings;
        matched = YES;
    } else if ([cls containsString:@"Search"] || [cls containsString:@"Find"]) {
        surface = SGBackgroundStickerSurfaceSearch;
        matched = YES;
    } else if ([cls containsString:@"Library"] || [cls containsString:@"YourLibrary"]) {
        surface = SGBackgroundStickerSurfaceLibrary;
        matched = YES;
    } else if ([cls containsString:@"Home"]) {
        surface = SGBackgroundStickerSurfaceHome;
        matched = YES;
    }
    if (matched) {
        SGBackgroundStickersAttachToView(vc.view, surface);
    }
}

%hook UIViewController
- (void)viewDidLayoutSubviews {
    %orig;
    sg_attachStickerToControllerIfMatched((UIViewController *)self);
}
%end

%ctor {
    %init;
    SGLog(@"background stickers: surface hooks ready");
}
