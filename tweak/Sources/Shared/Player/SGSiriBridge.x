#import <Foundation/Foundation.h>
#import <MediaPlayer/MediaPlayer.h>
#import "Core/SGCore.h"

@interface SGSiriBridge : NSObject
+ (BOOL)handleURL:(NSURL *)url;
+ (void)registerRemoteCommands;
@end

static NSString *const kSGDuoGroupID = @"group.com.spotifyglass.duo";
static NSString *const kSGDuoStateKey = @"SGDuoPlaybackState";

@implementation SGSiriBridge

+ (BOOL)handleURL:(NSURL *)url {
    if (!url || ![[url.scheme lowercaseString] isEqualToString:@"spotifyglass"]) {
        return NO;
    }

    NSString *action = [[url.host lowercaseString] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!action.length) {
        action = [[url.path stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/"]] lowercaseString];
    }

    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    MPRemoteCommandCenter *rcc = MPRemoteCommandCenter.sharedCommandCenter;

    if ([action isEqualToString:@"play"]) {
        [nc postNotificationName:@"SGCommandPlayNotification" object:nil];
        [rcc.playCommand.targets enumerateObjectsUsingBlock:^(id obj, NSUInteger idx, BOOL *stop) {
            (void)obj; (void)idx; *stop = YES;
        }];
        return YES;
    }
    if ([action isEqualToString:@"pause"]) {
        [nc postNotificationName:@"SGCommandPauseNotification" object:nil];
        return YES;
    }
    if ([action isEqualToString:@"next"]) {
        [nc postNotificationName:@"SGCommandNextTrackNotification" object:nil];
        return YES;
    }
    if ([action isEqualToString:@"previous"] || [action isEqualToString:@"prev"]) {
        [nc postNotificationName:@"SGCommandPreviousTrackNotification" object:nil];
        return YES;
    }
    if ([action isEqualToString:@"toggle-lyrics"] || [action isEqualToString:@"lyrics"]) {
        [nc postNotificationName:@"SGToggleLyricsNotification" object:nil];
        return YES;
    }
    if ([action isEqualToString:@"shuffle"]) {
        [nc postNotificationName:@"SGToggleShuffleNotification" object:nil];
        return YES;
    }
    if ([action isEqualToString:@"duo-sync"]) {
        [self syncDuoState];
        return YES;
    }
    return NO;
}

+ (void)syncDuoState {
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:kSGDuoGroupID];
    NSDictionary *nowPlaying = MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo;
    if (!defaults || !nowPlaying) return;

    NSMutableDictionary *payload = [NSMutableDictionary dictionary];
    payload[@"title"] = nowPlaying[MPMediaItemPropertyTitle] ?: @"";
    payload[@"artist"] = nowPlaying[MPMediaItemPropertyArtist] ?: @"";
    payload[@"rate"] = nowPlaying[MPNowPlayingInfoPropertyPlaybackRate] ?: @0;
    payload[@"updatedAt"] = @([[NSDate date] timeIntervalSince1970]);
    payload[@"source"] = @"iphone-duo";

    [defaults setObject:payload forKey:kSGDuoStateKey];
    [defaults synchronize];
    [NSNotificationCenter.defaultCenter postNotificationName:@"SGDuoStateUpdatedNotification" object:payload];
}

+ (void)registerRemoteCommands {
    MPRemoteCommandCenter *rcc = MPRemoteCommandCenter.sharedCommandCenter;
    rcc.playCommand.enabled = YES;
    rcc.pauseCommand.enabled = YES;
    rcc.nextTrackCommand.enabled = YES;
    rcc.previousTrackCommand.enabled = YES;
    rcc.togglePlayPauseCommand.enabled = YES;
}

@end

%hook UIApplication
- (BOOL)application:(UIApplication *)application openURL:(NSURL *)url options:(NSDictionary<UIApplicationOpenURLOptionsKey,id> *)options {
    if ([SGSiriBridge handleURL:url]) {
        return YES;
    }
    return %orig;
}
%end

%ctor {
    %init;
    [SGSiriBridge registerRemoteCommands];
}
