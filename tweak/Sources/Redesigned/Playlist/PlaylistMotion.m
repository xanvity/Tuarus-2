#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "PlaylistMotion.h"

NSNotificationName const SGPlaylistMotionDidChangeNotification = @"spotifyglass.playlist.animatedCover.didChange";

BOOL SGPlaylistMotionEnabled(void) {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{SGKeyPlaylistAnimatedCover: @YES}];
    return SGFlag(SGKeyPlaylistAnimatedCover, YES);
}

UIViewController *SGPlaylistMotionSettingsPage(void) {
    SGModRow *enabled = SGOptionRow(@"Animated playlist cover",
        @"Use the playing track's Canvas or animated artwork in the playlist header", SGKeyPlaylistAnimatedCover);
    enabled.changed = ^(BOOL on) {
        [[NSNotificationCenter defaultCenter] postNotificationName:SGPlaylistMotionDidChangeNotification object:nil];
    };
    return [[SGModPage alloc] initWithTitle:@"Animated playlist cover"
        intro:@"When a playlist is playing, its large header artwork can show the current track's Canvas or supported animated artwork instead of staying static."
        sections:@[SGSection(nil, @[enabled])]
        footer:@"The effect uses Taurus's existing animated-artwork sources. Tracks without an available motion clip keep the normal playlist cover."];
}
